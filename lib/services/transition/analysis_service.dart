// lib/services/transition/analysis_service.dart
//
// Finds out what AutoMix needs to know about a song, once, and remembers it.
//
//   request(id) -> [already known?] -> [saved?] -> get the audio -> decode to a
//   PCM file -> analyse it (isolate) -> save -> tell the engine
//
// ONE AT A TIME, at the pace of a background job: a decode is a few hundred ms
// of CPU and an analysis another 200 ms, and nothing here is worth a dropped
// frame in the animation the listener is looking at. The decoded song is ~10 MB
// of samples, and none of it passes through the UI isolate: the decoder writes
// it to a file, and one background isolate reads, splits and measures it.
//
// WHAT IT WILL NOT DO, by default
//   * spend mobile data - a song is a few MB, so over cellular it waits for the
//     listener to allow it (TransitionSettings.analyzeOnCellular)
//   * run offline, in low-data mode, or when AutoMix is off
//   * retry a song that failed, for ten minutes (a region-locked or damaged
//     file would otherwise be fetched on every tick of the engine)
//
// Everything platform-shaped (the decoder, the download, the isolate, the
// database) is injected, so the logic is tested without a device.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../thermal_service.dart';
import 'audio_analyzer.dart';
import 'beat_logits_source.dart';
import 'beat_this_postprocess.dart';
import 'track_analysis.dart';

/// Where the audio of a song can be read from.
class AnalysisSource {
  const AnalysisSource.file(String this.path)
      : url = null,
        headers = null,
        cacheTo = null;
  const AnalysisSource.network(String this.url, {this.headers, this.cacheTo})
      : path = null;

  final String? path;
  final String? url;
  final Map<String, String>? headers;

  /// Where the player keeps a finished copy of this song. If the analysis has
  /// to download the song anyway, it downloads it THERE - when nothing else is
  /// writing that file and the download is provably whole - and the player then
  /// plays that copy instead of fetching the song a second time.
  final String? cacheTo;

  bool get isLocal => path != null;
}

typedef AnalysisLocator = Future<AnalysisSource?> Function(String trackId);

/// The decoded audio the analyser works on: the mid ((L+R)/2) that beats and
/// levels are read from, and the side ((L-R)/2) the loudness meter needs.
class DecodedAudio {
  const DecodedAudio(this.mid, [this.side]);

  /// Splits interleaved left/right samples into mid and side. A trailing half
  /// frame is dropped.
  factory DecodedAudio.fromInterleavedStereo(Int16List st) {
    final frames = st.length ~/ 2;
    final mid = Int16List(frames);
    final side = Int16List(frames);
    for (var i = 0; i < frames; i++) {
      final l = st[2 * i];
      final r = st[2 * i + 1];
      mid[i] = (l + r) >> 1;
      side[i] = (l - r) >> 1;
    }
    return DecodedAudio(mid, side);
  }

  final Int16List mid;
  final Int16List? side;
}

/// The audio of the file at [path], or null if it cannot be decoded.
typedef AnalysisDecoder = Future<DecodedAudio?> Function(String path, int rate);

/// Copies [source] to a local file and returns its path (the caller deletes it).
typedef AnalysisFetcher = Future<String?> Function(AnalysisSource source);

typedef AnalysisRunner = Future<TrackAnalysis> Function(AnalysisInput input);

/// Decodes [maxSeconds] of the file at [path] from [startMs] and measures that part, off the UI isolate;
/// every time in the result is on the SONG's timeline (see [AnalysisInput.regionStartMs]). Null if the
/// file cannot be decoded.
typedef AnalysisRegionRunner = Future<TrackAnalysis?> Function(
    String path, int rate, String trackId, int durationMs,
    {required int startMs, required int maxSeconds, BeatLogits? logits});

/// Decodes the file at [path] and measures it, off the UI isolate. Null if the
/// file cannot be decoded. [durationMs] is the song's own, 0 when not known. [logits] are what the
/// Beat This! network said about the song, when it ran: the beat grid is then read from them.
typedef AnalysisFileRunner = Future<TrackAnalysis?> Function(
    String path, int rate, String trackId, int durationMs, {BeatLogits? logits});

/// What the analyser is given for [audio]: the song's own duration when the
/// player knows it, else the length of what was decoded.
AnalysisInput _inputFor(DecodedAudio audio, String trackId, int durationMs,
        [BeatLogits? logits, int regionStartMs = 0]) =>
    AnalysisInput(
      pcm: audio.mid,
      side: audio.side,
      trackId: trackId,
      durationMs: durationMs > 0
          ? durationMs
          : audio.mid.length * 1000 ~/ AudioAnalyzer.sampleRate,
      beatLogits: logits,
      regionStartMs: regionStartMs,
    );

/// Measures the PCM the decoder wrote to [pcmPath]: interleaved little-endian
/// 16-bit left/right at [AudioAnalyzer.sampleRate]. Null if it holds no audio.
///
/// Runs on a background isolate (see [AnalysisPlatform.analyzeFile]), so it is
/// top-level and takes plain values only. It does not delete the file; whoever
/// asked for the decode owns it.
TrackAnalysis? analyzePcmFile(String pcmPath, String trackId, int durationMs,
    [BeatLogits? logits, int regionStartMs = 0]) {
  final bytes = File(pcmPath).readAsBytesSync();
  // Every platform Flutter runs on is little-endian, so the bytes ARE the
  // samples. A file read comes back in a buffer of its own, which an Int16List
  // can sit on.
  final st = Int16List.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes ~/ 2);
  final audio = DecodedAudio.fromInterleavedStereo(st);
  if (audio.mid.isEmpty) return null;
  return analyzeInput(_inputFor(audio, trackId, durationMs, logits, regionStartMs));
}

/// What a fast first pass over part of a song may say about it. [tail]: the last part (the song as the
/// OUTGOING one of a mix), else the head (as the INCOMING one). The fields a part cannot know are
/// cleared: a head knows nothing of the song's end, and a tail nothing of its start. [fromMs, toMs) is
/// the part. The row is marked [TrackAnalysis.srcRegion]; its loudness is approximate.
TrackAnalysis regionRowOf(TrackAnalysis part, {required bool tail, required int fromMs, required int toMs}) =>
    TrackAnalysis(
      trackId: part.trackId,
      durationMs: part.durationMs,
      audibleStartMs: tail ? 0 : part.audibleStartMs,
      mixInMs: tail ? 0 : part.mixInMs,
      outroStartMs: tail ? part.outroStartMs : 0,
      contentEndMs: tail ? part.contentEndMs : 0,
      mixOutMs: tail ? part.mixOutMs : 0,
      bpm: part.bpm,
      beatConfidence: part.beatConfidence,
      beatsMs: part.beatsMs,
      downbeatsMs: part.downbeatsMs,
      integratedLufs: part.integratedLufs,
      levelsLufs: part.levelsLufs,
      src: TrackAnalysis.srcRegion,
      key: part.key,
      keyConf: part.keyConf,
      regionFromMs: fromMs,
      regionToMs: toMs,
      vocal: part.vocal,
      vocalFromMs: part.vocalFromMs,
      hardEnd: tail && part.hardEnd, // a head knows nothing of how the song ends
    );

/// Whether this device may spend mobile data on analysis right now.
typedef NetworkPolicy = Future<bool> Function({required bool allowCellular});

// ── Storage ─────────────────────────────────────────────────────────────────

abstract class AnalysisStore {
  Future<TrackAnalysis?> read(String trackId);
  Future<void> write(TrackAnalysis analysis);
}

class MemoryAnalysisStore implements AnalysisStore {
  final Map<String, TrackAnalysis> _rows = <String, TrackAnalysis>{};

  @override
  Future<TrackAnalysis?> read(String trackId) async => _rows[trackId];

  @override
  Future<void> write(TrackAnalysis analysis) async =>
      _rows[analysis.trackId] = analysis;
}

/// One row per song, newest kept. A result is ~3 KB (the beat list dominates),
/// so a thousand songs are a few MB.
class SqfliteAnalysisStore implements AnalysisStore {
  SqfliteAnalysisStore({this.maxRows = 1000});

  final int maxRows;
  static const String _file = 'track_analysis_v1.db';
  static const String _table = 'track_analysis';

  Future<Database>? _db;
  int _writes = 0;

  Future<Database> _open() => _db ??= () async {
        final dir = await getDatabasesPath();
        return openDatabase(
          p.join(dir, _file),
          version: 1,
          onCreate: (db, _) => db.execute('CREATE TABLE $_table('
              'track_id TEXT PRIMARY KEY, duration_ms INTEGER NOT NULL, '
              'json TEXT NOT NULL, updated INTEGER NOT NULL)'),
        );
      }();

  @override
  Future<TrackAnalysis?> read(String trackId) async {
    try {
      final db = await _open();
      final rows = await db.query(_table,
          columns: ['json'], where: 'track_id = ?', whereArgs: [trackId], limit: 1);
      if (rows.isEmpty) return null;
      return TrackAnalysis.decode(rows.first['json']! as String);
    } catch (e) {
      if (kDebugMode) debugPrint('AnalysisStore: read failed: $e');
      return null;
    }
  }

  @override
  Future<void> write(TrackAnalysis analysis) async {
    try {
      final db = await _open();
      await db.insert(
        _table,
        {
          'track_id': analysis.trackId,
          'duration_ms': analysis.durationMs,
          'json': analysis.encode(),
          'updated': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (++_writes % 50 == 0) {
        await db.execute('DELETE FROM $_table WHERE track_id NOT IN '
            '(SELECT track_id FROM $_table ORDER BY updated DESC LIMIT $maxRows)');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('AnalysisStore: write failed: $e');
    }
  }
}

// ── Platform pieces ─────────────────────────────────────────────────────────

class AnalysisPlatform {
  const AnalysisPlatform._();

  static const MethodChannel _channel = MethodChannel('mine_music/audio_decode');

  /// Only Android has a decoder wired up so far.
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Has the platform decode [path] to a PCM file in the temp directory, then
  /// measures that file on a background isolate, and returns only the analysis.
  /// The ~10 MB of samples never reach the UI isolate (and the channel carries
  /// a byte count, not the song). Null if the file cannot be decoded.
  static Future<TrackAnalysis?> analyzeFile(
      String path, int rate, String trackId, int durationMs,
      {BeatLogits? logits}) async {
    if (!supported) return null;
    final dir = await getTemporaryDirectory();
    final pcm = p.join(dir.path, 'automix_${DateTime.now().microsecondsSinceEpoch}.pcm');
    try {
      final written = await _channel.invokeMethod<int>('decodeToFile', {
        'path': path,
        'rate': rate,
        'maxSeconds': AnalysisService.maxSongMs ~/ 1000,
        'channels': 2,
        'out': pcm,
      });
      if (written == null || written < 2) return null;
      return await Isolate.run(() => analyzePcmFile(pcm, trackId, durationMs, logits));
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('AnalysisPlatform: decode failed: ${e.message}');
      return null;
    } finally {
      await _delete(pcm);
    }
  }

  /// [analyzeFile] for PART of a song: [maxSeconds] of [path] from [startMs] (a whole second), measured with
  /// every time on the song's own timeline. A file that holds only the first bytes of the song (a head)
  /// ends where its bytes do.
  static Future<TrackAnalysis?> analyzeRegion(
      String path, int rate, String trackId, int durationMs,
      {required int startMs, required int maxSeconds, BeatLogits? logits}) async {
    if (!supported) return null;
    final dir = await getTemporaryDirectory();
    final pcm = p.join(dir.path, 'automix_${DateTime.now().microsecondsSinceEpoch}.pcm');
    try {
      final written = await _channel.invokeMethod<int>('decodeToFile', {
        'path': path,
        'rate': rate,
        'maxSeconds': maxSeconds,
        'startMs': startMs,
        'channels': 2,
        'out': pcm,
      });
      if (written == null || written < 2) return null;
      return await Isolate.run(() => analyzePcmFile(pcm, trackId, durationMs, logits, startMs));
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('AnalysisPlatform: region decode failed: ${e.message}');
      return null;
    } finally {
      await _delete(pcm);
    }
  }

  /// A song is 3-6 MB; anything past this is not a song.
  static const int maxBytes = 48 * 1024 * 1024;

  static Future<String?> fetch(AnalysisSource source) async {
    final url = source.url;
    if (url == null) return source.path;

    final shared = source.cacheTo;
    final shareable = shared != null &&
        !File(shared).existsSync() &&
        !File('$shared.part').existsSync();
    final dir = await getTemporaryDirectory();
    final target = shareable
        ? '$shared.analysis'
        : p.join(dir.path, 'automix_${DateTime.now().microsecondsSinceEpoch}.audio');
    final cancel = CancelToken();
    try {
      final response = await Dio().download(
        url,
        target,
        cancelToken: cancel,
        options: Options(
          // The stream servers expect a range request, as the player makes.
          headers: <String, String>{'Range': 'bytes=0-', ...?source.headers},
          receiveTimeout: const Duration(seconds: 40),
          sendTimeout: const Duration(seconds: 15),
        ),
        onReceiveProgress: (received, total) {
          if (received > maxBytes || total > maxBytes) cancel.cancel('too large');
        },
      );
      if (shareable) {
        // Promote it to the player's cache only if it is provably the whole
        // song: the server said how long the body was and that is what arrived.
        // A truncated file under the cache's final name would play as a song
        // that ends early.
        final expected =
            int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '');
        final got = await File(target).length();
        if (expected != null &&
            expected == got &&
            got > 100000 &&
            !File(shared).existsSync() &&
            !File('$shared.part').existsSync()) {
          await File(target).rename(shared);
          return shared;
        }
      }
      return target;
    } catch (e) {
      if (kDebugMode) debugPrint('AnalysisPlatform: fetch failed: $e');
      await _delete(target);
      return null;
    }
  }
  static Future<void> _delete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<bool> networkAllowed({required bool allowCellular}) async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet)) {
        return true;
      }
      return allowCellular && results.contains(ConnectivityResult.mobile);
    } catch (_) {
      return false;
    }
  }
}

// ── The service ─────────────────────────────────────────────────────────────

class AnalysisService {
  AnalysisService({
    required this.locate,
    required this.isEnabled,
    required this.allowCellular,
    required this.onResult,
    AnalysisStore? store,
    AnalysisFileRunner? analyzeFile,
    AnalysisRegionRunner? analyzeRegion,
    AnalysisDecoder? decode,
    AnalysisFetcher? fetch,
    AnalysisRunner? run,
    this.beats,
    NetworkPolicy? network,
    bool? supported,
    ValueListenable<ThermalStatus>? thermal,
    DateTime Function()? now,
    this.cooldown = const Duration(minutes: 10),
    this.maxKnown = 200,
  })  : store = store ?? SqfliteAnalysisStore(),
        _thermal = thermal,
        _analyze = analyzeFile ??
            _inTwoStages(decode, run) ??
            AnalysisPlatform.analyzeFile,
        _analyzeRegion = analyzeRegion ?? AnalysisPlatform.analyzeRegion,
        _fetch = fetch ?? AnalysisPlatform.fetch,
        _network = network ?? AnalysisPlatform.networkAllowed,
        _supported = supported ?? AnalysisPlatform.supported,
        _now = now ?? DateTime.now;

  /// Tests that fake the decoder and the isolate separately pass [decode] and
  /// [run] together (and no [analyzeFile]); this joins them into the one stage
  /// the service works with. Production passes neither.
  static AnalysisFileRunner? _inTwoStages(
      AnalysisDecoder? decode, AnalysisRunner? run) {
    if (decode == null || run == null) return null;
    return (path, rate, trackId, durationMs, {logits}) async {
      final audio = await decode(path, rate);
      if (audio == null || audio.mid.isEmpty) return null;
      return run(_inputFor(audio, trackId, durationMs, logits));
    };
  }

  final AnalysisLocator locate;
  final bool Function() isEnabled;
  final bool Function() allowCellular;

  /// A result landed (the engine re-plans).
  final void Function() onResult;

  /// The Beat This! network, when this platform has one. Null: the Dart tracker reads every song, as
  /// it did before. Present but not ready (the model is not on the device yet): the same, and a song
  /// measured that way is measured again, lazily, once it is ready.
  final BeatLogitsSource? beats;

  final AnalysisStore store;
  final AnalysisFileRunner _analyze;
  final AnalysisRegionRunner _analyzeRegion;
  final AnalysisFetcher _fetch;
  final NetworkPolicy _network;
  final bool _supported;
  final ValueListenable<ThermalStatus>? _thermal;
  final DateTime Function() _now;
  final Duration cooldown;
  final int maxKnown;

  /// Longer than this is not a song (a DJ set, a podcast, an audiobook chapter):
  /// the decode alone would hold ~90 MB of samples, and there is no transition
  /// to plan into the end of one.
  static const int maxSongMs = 12 * 60 * 1000;

  // Insertion-ordered: the oldest is first.
  final LinkedHashMap<String, TrackAnalysis> _known =
      LinkedHashMap<String, TrackAnalysis>();
  final Map<String, DateTime> _failed = <String, DateTime>{};

  /// Songs whose measurement by the Dart tracker was offered a second one by the network in this
  /// session (done, or refused for the song's own sake): not offered again until the app restarts.
  final Set<String> _upgradeTried = <String>{};

  /// Songs the network could not look at right now (a mix was running, the phone was hot): when to ask again.
  final Map<String, DateTime> _upgradeAfter = <String, DateTime>{};

  /// How long a refusal for the moment (BUSY, THERMAL, STOPPED) waits before the song is offered again.
  static const Duration upgradeRetry = Duration(seconds: 60);
  final Queue<_Job> _queue = Queue<_Job>();
  final Set<String> _pending = <String>{};
  bool _running = false;
  bool _disposed = false;

  /// Songs analysed in this session (for tests and diagnostics).
  int analysed = 0;

  /// What is known about [trackId], right now, without waiting for anything.
  TrackAnalysis? lookup(String trackId, int durationMs) {
    final a = _known[trackId];
    if (a == null || !a.isUsable || !a.matchesDuration(durationMs)) return null;
    return a;
  }

  /// Ask for [trackId] to be analysed. Cheap and idempotent: the engine calls
  /// it on every tick.
  void request(String trackId, {int durationMs = 0}) {
    if (_disposed || !_supported || !isEnabled()) return;
    final known = lookup(trackId, durationMs);
    if (known != null && !known.isRegion && !_wantsUpgrade(known)) return;
    if (_pending.contains(trackId)) return;
    final failedAt = _failed[trackId];
    if (failedAt != null && _now().difference(failedAt) < cooldown) return;
    _pending.add(trackId);
    _queue.add(_Job(trackId, durationMs));
    unawaited(_pump());
  }

  /// A fast first pass over part of a song (see [regionRowOf]): its [tail] (the last [regionTailMs], for the
  /// song as the OUTGOING one of a mix) or its head (for the INCOMING one), read from [path]: a file that
  /// holds that part of the song (the first bytes fetched with Range requests, or the song's cache file).
  /// Only for a song with no full measurement; one is asked for as usual and replaces this row. One at a
  /// time with the full jobs, and under the same rules (enabled, not THERMAL_STATUS_SEVERE).
  void requestRegion(String trackId, {required String path, required bool tail, required int durationMs}) {
    if (_disposed || !_supported || !isEnabled() || durationMs <= 0 || durationMs > maxSongMs) return;
    final known = lookup(trackId, durationMs);
    if (known != null && (!known.isRegion || (tail ? known.coversTail : known.coversHead))) return;
    final key = '$trackId|${tail ? 'tail' : 'head'}';
    if (!_regionPending.add(key)) return;
    final failedAt = _failed[key];
    if (failedAt != null && _now().difference(failedAt) < cooldown) {
      _regionPending.remove(key);
      return;
    }
    _queue.add(_Job(trackId, durationMs, region: _RegionJob(path, tail, key)));
    unawaited(_pump());
  }

  /// The tail a region pass reads, and how much of a head.
  static const int regionTailMs = 75000;
  static const int regionHeadMs = 45000;
  final Set<String> _regionPending = <String>{};

  /// Songs analysed from a part of them in this session (for tests and diagnostics).
  int regionAnalysed = 0;

  Future<void> _workRegion(_Job job) async {
    final region = job.region!;
    try {
      if (!isEnabled() || _disposed) return;
      final have = lookup(job.id, job.durationMs);
      if (have != null && (!have.isRegion || (region.tail ? have.coversTail : have.coversHead))) return;
      if (_thermal == null) await ThermalService.instance.refresh();
      if ((_thermal ?? ThermalService.instance.status).value.isSevere) return;

      final startMs = region.tail ? ((job.durationMs - regionTailMs).clamp(0, job.durationMs) ~/ 1000) * 1000 : 0;
      final spanMs = region.tail ? job.durationMs - startMs : math.min(regionHeadMs, job.durationMs);
      // The network reads a song from its start: the head, not the tail.
      BeatLogits? logits;
      final net = beats;
      if (!region.tail && net != null && net.isReady) {
        logits = (await net.logitsFor(region.path, maxSeconds: spanMs ~/ 1000)).logits;
      }
      if (_disposed) return;
      final part = await _analyzeRegion(region.path, AudioAnalyzer.sampleRate, job.id, job.durationMs,
          startMs: startMs, maxSeconds: (spanMs + 999) ~/ 1000, logits: logits);
      if (part == null) return _fail(region.key, 'undecodable region');
      if (_disposed) return;
      // A full measurement may have landed meanwhile: it stands.
      final now = lookup(job.id, job.durationMs);
      if (now != null && !now.isRegion) return;
      final row = regionRowOf(part, tail: region.tail, fromMs: startMs, toMs: startMs + spanMs);
      regionAnalysed++;
      _failed.remove(region.key);
      _remember(row);
      await store.write(row);
      onResult();
    } finally {
      _regionPending.remove(region.key);
    }
  }

  /// Whether [a], measured by the Dart tracker, should be measured again by the network: the
  /// network is on this device now, has not been tried on this song in this session (or was only
  /// turned away for the moment, and that moment is over).
  bool _wantsUpgrade(TrackAnalysis a) {
    final source = beats;
    if (source == null || !source.isReady || a.fromBeatModel) return false;
    if (_upgradeTried.contains(a.trackId)) return false;
    final after = _upgradeAfter[a.trackId];
    return after == null || !_now().isBefore(after);
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        final job = _queue.removeFirst();
        try {
          await _work(job);
        } catch (e) {
          _fail(job.id, 'unexpected: $e');
        } finally {
          if (job.region == null) _pending.remove(job.id);
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _work(_Job job) async {
    if (job.region != null) return _workRegion(job);
    if (!isEnabled()) return; // switched off while it waited

    // What is already known of this song stays in use while a better measurement is made.
    var have = lookup(job.id, job.durationMs);
    if (have == null) {
      // Saved from an earlier session.
      final saved = await store.read(job.id);
      if (saved != null && saved.isUsable && saved.matchesDuration(job.durationMs)) {
        _remember(saved);
        onResult();
        have = saved;
      }
    }
    // A region row is a stand-in for a measurement that has not been made: the full one is made as if there
    // were none, and replaces it.
    if (have != null && have.isRegion) have = null;
    var upgrading = false;
    if (have != null) {
      // Measured by the Dart tracker, and the network is here now: measure it again, once.
      if (!_wantsUpgrade(have)) return;
      upgrading = true;
      _upgradeTried.add(job.id);
    }

    if (job.durationMs > maxSongMs) return _fail(job.id, 'too long to be a song');

    // A phone at THERMAL_STATUS_SEVERE is missing the vsync of every frame, and
    // the decode and the measurement below are what keep it there. Nothing
    // waits for them, so a job that has not started leaves the song unmeasured:
    // the engine plans a plain crossfade, exactly as when analysis is
    // unavailable, and asks again on its next tick. A refusal is not a failure,
    // so there is no cooldown. An analysis already past this point finishes.
    //
    // The OS listener goes with the activity while this engine lives on, so a
    // "severe" heard before the UI was swiped away can be stale: read it fresh
    // (one channel call per analysis). Not when a status was injected.
    if (_thermal == null) await ThermalService.instance.refresh();
    if ((_thermal ?? ThermalService.instance.status).value.isSevere) return;

    final source = await locate(job.id);
    if (source == null) {
      if (upgrading) _upgradeTried.remove(job.id);
      return; // not known right now; the engine will ask again
    }
    if (upgrading && !source.isLocal) {
      // A better measurement is not worth a download: it waits until the song is on the device.
      _upgradeTried.remove(job.id);
      _upgradeAfter[job.id] = _now().add(const Duration(minutes: 10));
      return;
    }
    if (!source.isLocal &&
        !await _network(allowCellular: allowCellular())) {
      return; // metered or offline: wait, do not remember it as a failure
    }
    if (!isEnabled() || _disposed) return;

    String? path;
    var temporary = false;
    try {
      if (source.isLocal) {
        path = source.path;
      } else {
        path = await _fetch(source);
        // Anything but the player's own cache copy is ours to delete.
        temporary = path != source.cacheTo;
      }
      if (path == null) return _fail(job.id, 'no audio');

      // The network, when it is on this device. Whatever it cannot do, the Dart tracker still can.
      BeatLogits? logits;
      final net = beats;
      if (net != null && net.isReady) {
        final asked = await net.logitsFor(path, maxSeconds: maxSongMs ~/ 1000);
        logits = asked.logits;
        if (logits == null) {
          if (asked.retrySoon) {
            // A mix is running or the phone is hot: not this song's fault. Ask again in a minute.
            _upgradeTried.remove(job.id);
            _upgradeAfter[job.id] = _now().add(upgradeRetry);
          } else {
            _upgradeTried.add(job.id);
          }
          if (kDebugMode) debugPrint('AnalysisService: ${job.id}: no beat network (${asked.refusal})');
          // A song that already has a measurement keeps it; no second one by the same tracker.
          if (upgrading) return;
        }
      }
      if (_disposed) return;

      final analysis = await _analyze(path, AudioAnalyzer.sampleRate, job.id, job.durationMs,
          logits: logits);
      if (analysis == null) return _fail(job.id, 'undecodable');
      if (_disposed) return;
      analysed++;
      _failed.remove(job.id);
      _remember(analysis);
      await store.write(analysis);
      onResult();
    } finally {
      if (temporary && path != null) await AnalysisPlatform._delete(path);
    }
  }

  void _remember(TrackAnalysis a) {
    _known.remove(a.trackId);
    _known[a.trackId] = a;
    while (_known.length > maxKnown) {
      _known.remove(_known.keys.first);
    }
  }

  void _fail(String id, String why) {
    _failed[id] = _now();
    if (kDebugMode) debugPrint('AnalysisService: $id: $why');
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
  }
}

class _Job {
  const _Job(this.id, this.durationMs, {this.region});
  final String id;
  final int durationMs;
  final _RegionJob? region;
}

class _RegionJob {
  const _RegionJob(this.path, this.tail, this.key);
  final String path;
  final bool tail;
  final String key;
}
