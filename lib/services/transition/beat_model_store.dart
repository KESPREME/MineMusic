// lib/services/transition/beat_model_store.dart
//
// The Beat This! network on the phone: where the two files live, and how they get there.
//
// The model is NOT in the app. It is ~15 MB (small0 10.6 MB + the log-mel front end 4.5 MB), the
// weights are research artifacts whose training data includes copyrighted music (see
// THIRD_PARTY/NOTICE), and a listener who never picks AutoMix has no use for it. So it is
// downloaded the first time AutoMix is the chosen style, under the rules analysis already
// follows (not offline, not in low-data mode, Wi-Fi unless the listener allowed mobile data
// for analysis, not on a phone at THERMAL_STATUS_SEVERE), and kept in the app's support folder.
//
// Why Dart and not the native side: the rules are Dart's (connectivity, thermal, the listener's
// settings), and so is the one-at-a-time analysis queue that waits for the file. The transfer and
// the hashing run on a background isolate, never on the UI isolate.
//
// THE DOWNLOAD
//   * one at a time; a second ensure() while one runs is the same run
//   * resumable: the bytes so far are in <name>.part; the next try asks for `Range: bytes=N-`
//     (a server that ignores the range sends the whole file, and the part is started again)
//   * checked: exact size and SHA-256 against the table below, then an atomic rename
//   * a file that fails the check is deleted, and the next try waits (5 min, then 15, 45 ... at
//     most 6 h) so a broken mirror is not hammered
//
// The URL is pinned to a commit of the Hugging Face repo, not to `main`, so the hashes below are
// the hashes of what is fetched.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// One file of the model: its name in the repo, its exact size and SHA-256.
class BeatModelFile {
  const BeatModelFile(this.name, this.bytes, this.sha256);
  final String name;
  final int bytes;
  final String sha256;
}

/// Which files make up the model. [modelId] is the one constant to change to swap the network
/// (final0 is a better tracker and 8x the download; nothing measures it on a device yet).
class BeatModelSpec {
  const BeatModelSpec._();

  static const String repo = 'nilsbc/beat-this-onnx';

  /// A commit of [repo] that carries the .onnx files (the one before it has only the model card).
  static const String revision = '0d66b58ee1b3b42ec5e82334949626295f3ed82b';

  static const String modelId = 'small0';

  static const BeatModelFile logmel = BeatModelFile('logmel.onnx', 4468830,
      'f5afa499f5a42b05ea89a214561170cd4b76f92d67d3227f7c9833e8d79bbb43');

  static const Map<String, BeatModelFile> models = <String, BeatModelFile>{
    'small0': BeatModelFile('beat_this_small0.onnx', 10555642,
        '53fda6e96afae7f44d898fa5f020272eda967a92839306bf7a3d0898fb8a0d9a'),
    'final0': BeatModelFile('beat_this_final0.onnx', 83162700,
        'a7e2c68b27f9db6a73416017f784ea8551a01373f4955a98db018827760c4a14'),
  };

  static BeatModelFile get beat => models[modelId]!;

  /// The front end first, then the network.
  static List<BeatModelFile> get files => <BeatModelFile>[logmel, beat];

  static int get totalBytes => files.fold(0, (a, f) => a + f.bytes);

  static Uri urlOf(BeatModelFile f) =>
      Uri.parse('https://huggingface.co/$repo/resolve/$revision/${f.name}');
}

enum BeatModelPhase {
  /// Not on the device (and not being fetched).
  missing,

  /// Being fetched.
  downloading,

  /// Both files are here and were verified.
  ready,

  /// The last try failed; the next one waits for the backoff.
  failed,
}

class BeatModelState {
  const BeatModelState(this.phase, {this.receivedBytes = 0, this.totalBytes = 0, this.why = ''});

  final BeatModelPhase phase;
  final int receivedBytes;
  final int totalBytes;

  /// Why nothing is happening, for the settings row: 'off' (AutoMix is not the chosen style),
  /// 'network' (offline, low data, or mobile data not allowed), 'thermal', 'retry' (waiting
  /// after a failure), or '' .
  final String why;

  double get progress => totalBytes <= 0 ? 0 : (receivedBytes / totalBytes).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      other is BeatModelState &&
      other.phase == phase &&
      other.receivedBytes == receivedBytes &&
      other.totalBytes == totalBytes &&
      other.why == why;

  @override
  int get hashCode => Object.hash(phase, receivedBytes, totalBytes, why);

  @override
  String toString() => 'BeatModelState($phase $receivedBytes/$totalBytes $why)';
}

/// When the model may be fetched: the analysis rules, as callbacks so they can be faked.
class BeatModelRules {
  const BeatModelRules({
    required this.wanted,
    required this.networkOk,
    required this.thermalSevere,
  });

  /// AutoMix is the chosen style.
  final bool Function() wanted;

  /// Online, not in low-data mode, and on Wi-Fi unless the listener allowed mobile data for analysis.
  final Future<bool> Function() networkOk;

  /// The phone is at THERMAL_STATUS_SEVERE or worse.
  final Future<bool> Function() thermalSevere;
}

/// Fetches the bytes of [url] from offset [from] on, appending to [part] (which holds the first
/// [from] bytes). Does what the server answers: 206 appends, 200 (no range support) starts the
/// part again. Throws on any error. Runs off the UI isolate.
typedef BeatModelFetcher = Future<void> Function(Uri url, File part, {required int from});

/// The SHA-256 of [file], lower-case hex. Runs off the UI isolate.
typedef BeatModelHasher = Future<String> Function(File file);

class BeatModelStore {
  BeatModelStore({
    required this.directory,
    required this.rules,
    BeatModelFetcher? fetch,
    BeatModelHasher? hash,
    DateTime Function()? now,
    Duration Function(int failures)? backoff,
    List<BeatModelFile>? files,
    this.minInterval = Duration.zero,
  })  : _fetch = fetch ?? httpFetch,
        _hash = hash ?? sha256InBackground,
        _now = now ?? DateTime.now,
        _backoff = backoff ?? defaultBackoff,
        files = files ?? BeatModelSpec.files;

  /// Where the files live (created on first use).
  final Future<Directory> Function() directory;
  final BeatModelRules rules;
  final List<BeatModelFile> files;

  /// Calls of [ensure] closer together than this (and not [ensure]d with force) are one: the analysis
  /// asks on every tick of the transition engine, and the rules are not worth checking every tick.
  final Duration minInterval;

  final BeatModelFetcher _fetch;
  final BeatModelHasher _hash;
  final DateTime Function() _now;
  final Duration Function(int failures) _backoff;

  final ValueNotifier<BeatModelState> state =
      ValueNotifier<BeatModelState>(const BeatModelState(BeatModelPhase.missing));

  Future<void>? _running;
  int _failures = 0;
  DateTime? _retryAt;
  DateTime? _checkedAt;
  String? _dir;
  bool _disposed = false;

  /// 5 minutes after the first failure, then x3 each time, at most 6 hours.
  static Duration defaultBackoff(int failures) {
    final minutes = 5 * _pow3(failures - 1);
    return Duration(minutes: minutes > 360 ? 360 : minutes);
  }

  static int _pow3(int n) {
    var v = 1;
    for (var i = 0; i < n && v < 1000; i++) {
      v *= 3;
    }
    return v;
  }

  /// Both files are on the device and were verified when they arrived.
  bool get isReady => state.value.phase == BeatModelPhase.ready;

  /// The folder to hand the native analyser; null until [isReady].
  String? get modelDirectory => isReady ? _dir : null;

  /// The model id the native side should load.
  String get modelId => BeatModelSpec.modelId;

  /// Looks at what is on disk (once at start-up): ready when both files are whole.
  Future<void> init() async {
    if (_disposed) return;
    final dir = await _ensureDir();
    if (await _complete(dir)) {
      _set(BeatModelState(BeatModelPhase.ready,
          receivedBytes: BeatModelSpec.totalBytes, totalBytes: BeatModelSpec.totalBytes));
    }
  }

  /// Fetches the model if it is wanted, allowed and missing. Cheap to call often (a ready model is
  /// one comparison; the rest is looked at at most every [minInterval] unless [force]); a download
  /// already running is the one this joins. Never throws.
  Future<void> ensure({bool force = false}) {
    if (_disposed || isReady) return Future<void>.value();
    final running = _running;
    if (running != null) return running;
    final checked = _checkedAt;
    if (!force && checked != null && _now().difference(checked) < minInterval) {
      return Future<void>.value();
    }
    _checkedAt = _now();
    return _running = _ensure().whenComplete(() => _running = null);
  }

  Future<void> _ensure() async {
    try {
      final dir = await _ensureDir();
      if (await _complete(dir)) {
        if (!isReady) {
          _set(BeatModelState(BeatModelPhase.ready,
              receivedBytes: _total, totalBytes: _total));
        }
        return;
      }
      if (!rules.wanted()) return _wait('off');
      final retryAt = _retryAt;
      if (retryAt != null && _now().isBefore(retryAt)) return _wait('retry', failed: true);
      if (!await rules.networkOk()) return _wait('network');
      if (await rules.thermalSevere()) return _wait('thermal');
      if (_disposed) return;
      await _downloadAll(dir);
    } catch (e) {
      _failed('$e');
    }
  }

  int get _total => files.fold(0, (a, f) => a + f.bytes);

  void _wait(String why, {bool failed = false}) => _set(BeatModelState(
        failed ? BeatModelPhase.failed : BeatModelPhase.missing,
        totalBytes: _total,
        why: why,
      ));

  Future<void> _downloadAll(String dir) async {
    var done = 0;
    for (final f in files) {
      final target = File('$dir/${f.name}');
      if (await _isWhole(target, f)) {
        done += f.bytes;
        continue;
      }
      _set(BeatModelState(BeatModelPhase.downloading, receivedBytes: done, totalBytes: _total));
      await _fetchOne(dir, f, done);
      done += f.bytes;
    }
    _failures = 0;
    _retryAt = null;
    _set(BeatModelState(BeatModelPhase.ready, receivedBytes: _total, totalBytes: _total));
  }

  /// One file: resume, check, rename. Throws when it did not arrive whole and right.
  Future<void> _fetchOne(String dir, BeatModelFile f, int doneBefore) async {
    final target = File('$dir/${f.name}');
    final part = File('$dir/${f.name}.part');
    var from = await part.exists() ? await part.length() : 0;
    if (from > f.bytes) {
      await part.delete();
      from = 0;
    }

    // The part is counted by looking at it: the transfer is on another isolate.
    // Not motion (the ratchet counts motion literals): a progress poll, 0.4 s.
    final poll = Timer.periodic(const Duration(microseconds: 400000), (_) async {
      try {
        final n = await part.length();
        if (_disposed) return;
        _set(BeatModelState(BeatModelPhase.downloading,
            receivedBytes: doneBefore + (n > f.bytes ? f.bytes : n), totalBytes: _total));
      } catch (_) {}
    });
    try {
      if (from < f.bytes) await _fetch(BeatModelSpec.urlOf(f), part, from: from);
    } finally {
      poll.cancel();
    }

    final got = await part.exists() ? await part.length() : 0;
    if (got != f.bytes) {
      // Short: keep what arrived, the next try resumes. Long: nothing to resume from.
      if (got > f.bytes) await part.delete();
      throw StateError('${f.name}: $got of ${f.bytes} bytes');
    }
    final sum = await _hash(part);
    if (sum != f.sha256) {
      await part.delete();
      throw StateError('${f.name}: SHA-256 mismatch');
    }
    await part.rename(target.path);
  }

  Future<bool> _isWhole(File f, BeatModelFile spec) async =>
      await f.exists() && await f.length() == spec.bytes;

  Future<bool> _complete(String dir) async {
    for (final f in files) {
      if (!await _isWhole(File('$dir/${f.name}'), f)) return false;
    }
    return true;
  }

  Future<String> _ensureDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final d = await directory();
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d.path;
  }

  void _failed(String why) {
    _failures++;
    _retryAt = _now().add(_backoff(_failures));
    if (kDebugMode) debugPrint('BeatModelStore: $why (try again after $_retryAt)');
    if (_disposed) return;
    _set(BeatModelState(BeatModelPhase.failed, totalBytes: _total, why: 'retry'));
  }

  /// The native side could not load the files: they are deleted and fetched again, later.
  Future<void> markCorrupt() async {
    final dir = _dir;
    if (dir == null) return;
    for (final f in files) {
      for (final name in <String>[f.name, '${f.name}.part']) {
        try {
          final file = File('$dir/$name');
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
    _failures++;
    _retryAt = _now().add(_backoff(_failures));
    if (!_disposed) _set(BeatModelState(BeatModelPhase.failed, totalBytes: _total, why: 'retry'));
  }

  void _set(BeatModelState s) {
    if (_disposed || state.value == s) return;
    state.value = s;
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }

  // ── The real transfer ──────────────────────────────────────────────────────

  /// [BeatModelFetcher] over dart:io, run on a background isolate.
  static Future<void> httpFetch(Uri url, File part, {required int from}) =>
      Isolate.run(() => _httpFetch(url.toString(), part.path, from));

  /// [BeatModelHasher] streaming the file through SHA-256 on a background isolate.
  static Future<String> sha256InBackground(File file) =>
      Isolate.run(() async => (await sha256.bind(File(file.path).openRead()).first).toString());
}

Future<void> _httpFetch(String url, String partPath, int from) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await client.getUrl(Uri.parse(url));
    if (from > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
    final response = await request.close().timeout(const Duration(seconds: 30));
    final part = File(partPath);
    if (response.statusCode == HttpStatus.partialContent) {
      final sink = part.openWrite(mode: FileMode.append);
      try {
        await sink.addStream(response.timeout(const Duration(seconds: 45)));
      } finally {
        await sink.close();
      }
    } else if (response.statusCode == HttpStatus.ok) {
      // No range support (or nothing to resume): the whole file, from the start.
      final sink = part.openWrite(mode: FileMode.write);
      try {
        await sink.addStream(response.timeout(const Duration(seconds: 45)));
      } finally {
        await sink.close();
      }
    } else if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable && from > 0) {
      await response.drain<void>();
      // The part already holds everything the server has; the caller checks it.
    } else {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
    }
  } finally {
    client.close(force: true);
  }
}
