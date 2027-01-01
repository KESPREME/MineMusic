import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/track.dart';
import '../app_platform.dart';
import 'chunked_downloader.dart';
import 'download_failure.dart';

String _jsonEncodeData(Object data) => jsonEncode(data);
List<dynamic> _jsonDecodeData(String s) => jsonDecode(s) as List<dynamic>;

/// Owns the download engine: file IO, metadata persistence, progress,
/// concurrency limit, queue and cancellation.
///
/// The [MusicProvider] remains the façade the UI talks to; this manager holds
/// the state. Business hooks are injected so the manager never reaches into
/// playback or network internals:
///  - [resolveStreamForTrack] converts + resolves a playable URL.
///  - [onMessage] reports user-facing status strings.
///  - [onTransientFailure] lets the provider enqueue its generic retry op.
///  - [isOffline] / [isConnected] gate when downloads may run.
///  - [stopActiveTrack] is invoked before deleting a currently playing file.
///  - [onNoSpace] says the queue has stopped for want of room.
///
/// Every song asked for and not yet on the phone is persisted, in the order it
/// was asked for, and is back in the queue at the next start.
///  - [removeLocalTrackByPath] keeps the local-music list in sync when a
///    downloaded file disappears on disk.
///  - [artworkRecoveryPath] lets the palette engine recover legacy artwork.
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.resolveStreamForTrack,
    required this.onMessage,
    required this.onTransientFailure,
    required this.isOffline,
    required this.isConnected,
    required this.stopActiveTrack,
    required this.removeLocalTrackByPath,
    this.cachedStreamFile,
    this.onStaleStream,
    this.onNoSpace,
    this.freeSpace = AppPlatform.freeBytes,
    this.queueWriteDelay = const Duration(milliseconds: 300),
    ChunkedDownloader? downloader,
    Future<Directory> Function()? baseDirectory,
    this.artworkTimeout = const Duration(seconds: 20),
  })  : _downloader = downloader ?? ChunkedDownloader(),
        _baseDirectory = baseDirectory ?? getApplicationSupportDirectory;

  /// The finished streaming-cache file of a song, if it has been played
  /// through: copied instead of downloaded again.
  final Future<String?> Function(String trackId)? cachedStreamFile;

  /// A resolved URL turned out to be expired (403/410): forget it so the next
  /// resolve gets a fresh one.
  final void Function(String streamId)? onStaleStream;

  /// The queue stopped because the phone is full.
  final void Function()? onNoSpace;

  /// Bytes free where [path] is, or null when that cannot be told.
  final Future<int?> Function(String path) freeSpace;

  /// Changes to the queue within this long are written once.
  final Duration queueWriteDelay;

  /// How long a cover may go without a byte before the song stops waiting.
  final Duration artworkTimeout;

  final ChunkedDownloader _downloader;
  final Future<Directory> Function() _baseDirectory;

  static const String _metadataKey = 'downloadedTracks';
  static const String _metadataCopyKey = '${_metadataKey}_unreadable';
  static const String _queueKey = 'downloadQueue';

  /// Room left over after a download, and what to wait for when the size of
  /// the one that did not fit is unknown.
  static const int _spareBytes = 5 * 1024 * 1024;
  static const int _unknownNeedBytes = 50 * 1024 * 1024;

  /// Files at once. Each one uses [ChunkedDownloader.connections] connections,
  /// so 3 is already 12 parallel ranges.
  static const int _maxConcurrent = 3;
  static const int _minValidFileBytes = 50 * 1024;
  static const Duration _progressThrottle = Duration(milliseconds: 200);

  final Future<ResolvedDownload?> Function(Track track) resolveStreamForTrack;
  final void Function(String message) onMessage;
  final void Function(String description, Future<void> Function() retry)
      onTransientFailure;
  final bool Function() isOffline;
  final bool Function() isConnected;
  final Future<void> Function(String trackId) stopActiveTrack;
  final void Function(String expectedPath) removeLocalTrackByPath;

  final Map<String, double> _downloadProgress = {};
  final Map<String, DateTime> _lastProgressNotify = {};
  final Map<String, bool> _isDownloading = {};
  final List<Track> _currentlyDownloadingTracks = [];
  final Map<String, CancelToken> _downloadCancelTokens = {};
  int _concurrentDownloads = 0;
  final List<Track> _downloadQueue = [];
  Map<String, Map<String, dynamic>> _metadata = {};
  List<Track>? _downloadedTracksCache;

  /// Every song asked for and not done with, in the order asked: queued,
  /// running, or waiting to be retried.
  final Map<String, Track> _pending = {};
  bool _queueRestored = false;
  Timer? _queueWrite;

  /// Stored entries this build cannot read, written back as they were.
  final List<Object?> _badEntries = [];

  /// The stored library could not be read and there is nowhere to copy it:
  /// nothing is saved over it.
  bool _keepStored = false;

  int? _spaceNeeded;

  /// The queue is waiting for room on the phone.
  bool get isPausedForSpace => _spaceNeeded != null;

  Map<String, double> get downloadProgress => Map.unmodifiable(_downloadProgress);

  /// Ticks as bytes arrive. The manager's own listeners hear what a download is
  /// (queued, running, finished, gone), not how far it has got.
  Listenable get progressChanges => _progressTicks;
  final ValueNotifier<int> _progressTicks = ValueNotifier<int>(0);
  Map<String, bool> get isDownloading => Map.unmodifiable(_isDownloading);
  List<Track> get currentlyDownloadingTracks =>
      List.unmodifiable(_currentlyDownloadingTracks);
  List<Track> get downloadQueue => List.unmodifiable(_downloadQueue);
  Map<String, Map<String, dynamic>> get metadata => _metadata;
  bool isDownloadingSync(String trackId) => _isDownloading[trackId] == true;
  bool isDownloadedMetadataSync(String trackId) =>
      _metadata.containsKey(trackId);

  // --- Directory layout -----------------------------------------------------

  Future<Directory> getDownloadsDirectory() async {
    final d = await _baseDirectory();
    final dl = Directory('${d.path}/offline_music');
    if (!await dl.exists()) await dl.create(recursive: true);
    return dl;
  }

  Future<String> _buildDownloadFilePath(String trackId) async =>
      // `.mp3` whatever the container (it is usually m4a/opus): kept because
      // existing downloads and the legacy artwork lookup rely on the name, and
      // the player identifies the format from the bytes, not the extension.
      '${(await getDownloadsDirectory()).path}/$trackId.mp3';

  Future<String> _buildArtDownloadPath(String trackId) async =>
      '${(await getDownloadsDirectory()).path}/$trackId.jpg';

  // --- Persistence ----------------------------------------------------------

  Future<void> loadMetadata() async {
    unawaited(_sweepStalePartials());
    await _loadLibrary();
    await _restoreQueue();
  }

  Future<void> _loadLibrary() async {
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString(_metadataKey);
      if (s != null) {
        final List<dynamic> l;
        try {
          l = await compute(_jsonDecodeData, s);
        } catch (_) {
          // Kept before anything is saved over it. One copy.
          final copy = p.getString(_metadataCopyKey);
          _keepStored = copy != s &&
              (copy != null || !await p.setString(_metadataCopyKey, s));
          rethrow;
        }
        final dDir = await getDownloadsDirectory();

        // Filled aside: nobody sees (or saves) a half-loaded library.
        final loaded = <String, Map<String, dynamic>>{};
        final bad = <Object?>[];
        for (var i in l) {
          try {
            String storedPath = i['filePath'] as String;
            String id = i['id'] as String;

            // Normalize path if it doesn't exist at stored location but exists
            // in the current downloads directory.
            String finalPath = storedPath;
            if (!await File(storedPath).exists()) {
              final filename = storedPath.split('/').last;
              final currentPath = '${dDir.path}/$filename';
              if (await File(currentPath).exists()) {
                if (kDebugMode) {
                  debugPrint("DownloadManager: Corrected path for $id: $storedPath -> $currentPath");
                }
                finalPath = currentPath;
              }
            }

            loaded[id] = {
              'track': Track.fromJson(Map<String, dynamic>.from(i['track'] as Map)),
              'filePath': finalPath,
              'artPath': i['artPath'] as String?,
              'downloadDate': i['downloadDate'] != null
                  ? DateTime.fromMillisecondsSinceEpoch(i['downloadDate'])
                  : null
            };
          } catch (_) {
            bad.add(i); // this one only
          }
        }
        _badEntries
          ..clear()
          ..addAll(bad);
        // A download may have finished meanwhile.
        final finishedMeanwhile = _metadata.isNotEmpty;
        _metadata = {...loaded, ..._metadata};
        // A list read before this point was cached without these songs.
        _invalidateCache();
        notifyListeners();
        if (finishedMeanwhile) await _saveMetadataInternal();
      }
      // A cover whose song could not be read is not a stray.
      if (_badEntries.isEmpty) unawaited(_sweepStrayCovers());
    } catch (e) {
      if (kDebugMode) debugPrint("DownloadManager: Error loading download metadata: $e");
      _metadata = {};
    }
  }

  // --- The queue on disk ------------------------------------------------------

  /// Puts back what was waiting when the app last closed. A song that is on the
  /// phone by now is dropped. Nothing starts here: see [processQueue].
  Future<void> _restoreQueue() async {
    if (_queueRestored) return;
    final waiting = <String, Track>{};
    var stored = false;
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString(_queueKey);
      if (s != null) {
        stored = true;
        for (final entry in jsonDecode(s) as List<dynamic>) {
          try {
            final t = Track.fromJson(Map<String, dynamic>.from(entry as Map));
            if (t.source != 'local' && !await _hasFile(t.id)) waiting[t.id] = t;
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('DownloadManager: the queue could not be read: $e');
    }
    // Older than anything asked for while this was being read.
    final newer = Map<String, Track>.of(_pending);
    _pending
      ..clear()
      ..addAll(waiting)
      ..addAll(newer);
    for (final t in waiting.values) {
      if (_isDownloading[t.id] != true) _requeue(t);
    }
    _queueRestored = true;
    if (stored || newer.isNotEmpty) _queueChanged();
    if (_downloadQueue.isNotEmpty) notifyListeners();
  }

  Future<bool> _hasFile(String id) async {
    final path = _metadata[id]?['filePath'] as String?;
    if (path == null) return false;
    final file = File(path);
    return await file.exists() && await file.length() > _minValidFileBytes;
  }

  void _queueChanged() {
    // Not before the stored queue has been read: the write would replace it.
    if (!_queueRestored) return;
    _queueWrite ??= Timer(queueWriteDelay, () => unawaited(_writeQueue()));
  }

  Future<void> _writeQueue() async {
    _queueWrite = null;
    try {
      final p = await SharedPreferences.getInstance();
      if (_pending.isEmpty) {
        await p.remove(_queueKey);
      } else {
        await p.setString(
            _queueKey, jsonEncode([for (final t in _pending.values) t.toJson()]));
      }
    } catch (e) {
      debugPrint('DownloadManager: the queue could not be saved: $e');
    }
  }

  @override
  void dispose() {
    if (_queueWrite != null) {
      _queueWrite!.cancel();
      unawaited(_writeQueue());
    }
    super.dispose();
  }

  /// Back into the queue, in its place in the order asked.
  void _requeue(Track track) {
    if (!_pending.containsKey(track.id) ||
        _downloadQueue.any((t) => t.id == track.id)) {
      return;
    }
    final order = _pending.keys.toList();
    final mine = order.indexOf(track.id);
    final at = _downloadQueue.indexWhere((t) => order.indexOf(t.id) > mine);
    _downloadQueue.insert(at < 0 ? _downloadQueue.length : at, track);
  }

  void _done(String trackId) {
    if (_pending.remove(trackId) != null) _queueChanged();
  }

  // --- Room on the phone --------------------------------------------------------

  Future<void> _checkRoom(int needed, String path) async {
    final free = await freeSpace(File(path).parent.path);
    if (free != null && free < needed + _spareBytes) {
      throw NoSpaceException(needed + _spareBytes);
    }
  }

  void _pauseForSpace(Object e) {
    final first = _spaceNeeded == null;
    _spaceNeeded = (e is NoSpaceException ? e.needed : null) ?? _unknownNeedBytes;
    if (first) onNoSpace?.call();
  }

  /// Tries the queue again: the listener asked for a download.
  void resume() {
    if (_spaceNeeded == null) return;
    _spaceNeeded = null;
    notifyListeners();
    _processQueue();
  }

  Future<void> _resumeIfRoom() async {
    final needed = _spaceNeeded;
    if (needed == null) return;
    final free = await freeSpace((await getDownloadsDirectory()).path);
    if (free != null && free >= needed) resume();
  }

  Future<void> saveMetadata() => _saveMetadataInternal();

  /// Encodes run on other isolates and can finish in either order: only the
  /// newest save is written. (Not a queue: nothing waits on an earlier save.)
  int _metadataSaves = 0;

  Future<void> _saveMetadataInternal() async {
    if (_keepStored) return;
    final save = ++_metadataSaves;
    final l = _metadata.values
        .map((m) => {
              'id': (m['track'] as Track).id,
              'filePath': m['filePath'],
              'artPath': m['artPath'],
              'downloadDate':
                  (m['downloadDate'] as DateTime?)?.millisecondsSinceEpoch,
              'track': (m['track'] as Track).toJson()
            })
        .cast<Object?>()
        .followedBy(_badEntries)
        .toList();
    try {
      final p = await SharedPreferences.getInstance();
      final encoded = await compute(_jsonEncodeData, l);
      if (save == _metadataSaves) await p.setString(_metadataKey, encoded);
    } catch (e) {
      onTransientFailure('Save dl meta', _saveMetadataInternal);
    }
  }

  /// Moves on whenever which songs are downloaded changes, so that a list can
  /// keep what it worked out from that.
  static int libraryRevision = 0;

  void _invalidateCache() {
    _downloadedTracksCache = null;
    libraryRevision++;
  }

  /// Pieces of downloads that never finished (the app was closed and the song
  /// was not downloaded again) are kept for a resume, but not forever.
  Future<void> _sweepStalePartials() async {
    try {
      final dir = await getDownloadsDirectory();
      final cutoff = DateTime.now().subtract(const Duration(days: 3));
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        if (!name.contains('.part') && !name.endsWith('.tmp')) continue;
        if ((await e.stat()).modified.isBefore(cutoff)) await e.delete();
      }
    } catch (_) {}
  }

  /// Covers no downloaded song owns. Earlier versions saved one for every song
  /// that was streamed, and they were counted as downloads. Only the names those
  /// covers had (a song id), and never one a running download may have written.
  Future<void> _sweepStrayCovers() async {
    try {
      final owned = {
        for (final m in _metadata.values)
          if (m['artPath'] is String) (m['artPath'] as String).split('/').last,
      };
      final dir = await getDownloadsDirectory();
      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        if (!name.endsWith('.jpg') || owned.contains(name)) continue;
        final id = name.substring(0, name.length - 4);
        if (_metadata.containsKey(id) || _isDownloading[id] == true) continue;
        if ((await e.stat()).modified.isBefore(cutoff)) await e.delete();
      }
    } catch (_) {}
  }

  // --- Core operations ------------------------------------------------------

  /// The listener asks for [track]. A queue paused for want of room is tried
  /// again, what was already waiting first.
  Future<void> downloadTrack(Track track) {
    resume();
    return _start(track);
  }

  Future<void> _start(Track track) async {
    final id = track.id;
    if (_isDownloading[id] == true) {
      onMessage("${track.trackName} downloading.");
      return;
    }
    if (track.source == 'local') {
      onMessage("Cannot download local files.");
      return;
    }
    // Only a song with metadata can already be downloaded; checking its file
    // is the one await, and it is skipped for new songs so the slot below is
    // taken in the same turn (a batch never overfills the limit).
    if (_metadata.containsKey(id)) {
      if (await isTrackDownloaded(id)) {
        onMessage("${track.trackName} downloaded.");
        _done(id);
        return;
      }
      if (_isDownloading[id] == true) return;
    }
    if (isOffline() || !isConnected()) {
      onMessage('Offline: Cannot download.');
      return;
    }
    if (_concurrentDownloads >= _maxConcurrent || isPausedForSpace) {
      _addToQueue(track);
      return;
    }
    await _runDownload(track);
  }

  /// Downloads paused by a dropped connection: their finished ranges are kept
  /// and they go back to the front of the queue (a user cancel discards).
  final Set<String> _pausedIds = {};

  Future<void> _runDownload(Track track) async {
    final id = track.id;
    CancelToken cT = CancelToken();
    _isDownloading[id] = true;
    _downloadProgress[id] = 0.0;
    _downloadCancelTokens[id] = cT;
    _concurrentDownloads++;
    _pending.putIfAbsent(id, () => track);
    _downloadQueue.removeWhere((t) => t.id == id);
    _queueChanged();
    if (!_currentlyDownloadingTracks.any((t) => t.id == id)) {
      _currentlyDownloadingTracks.add(track);
    }
    notifyListeners();

    String fP = '';
    try {
      fP = await _buildDownloadFilePath(id);

      // Artwork in parallel and off the progress bar: it is a few KB and must
      // never hold up, or be mistaken for, the song.
      final art = _downloadArtwork(track, cT);

      // Played all the way through already: the streaming cache has every
      // byte. Copy it instead of fetching the song again.
      final cached = await cachedStreamFile?.call(id);
      if (cached != null && await File(cached).exists()) {
        await _checkRoom(await File(cached).length(), fP);
        await File(cached).copy('$fP.tmp');
        if (await File(fP).exists()) await File(fP).delete();
        await File('$fP.tmp').rename(fP);
        _setProgress(id, 1);
      } else {
        await _transfer(track, fP, cT);
      }

      final aP = await art;
      if (cT.isCancelled) throw const DownloadCancelled();

      // Validate file size before saving metadata
      final file = File(fP);
      if (await file.exists() && await file.length() > _minValidFileBytes) {
        _metadata[id] = {
          'track': track,
          'filePath': fP,
          'artPath': aP,
          'downloadDate': DateTime.now()
        };
        await saveMetadata();
        _invalidateCache();
        _done(id);
        onMessage("${track.trackName} downloaded.");
      } else {
        // File too small or missing - likely an error page or empty
        if (await file.exists()) await file.delete();
        throw Exception("Download failed: File corrupt or too small.");
      }
    } catch (e) {
      final paused = _pausedIds.remove(id);
      if (paused) {
        // Connection dropped: keep the finished ranges, resume first.
        _requeue(track);
      } else if (cT.isCancelled || e is DownloadCancelled) {
        _done(id);
        onMessage("${track.trackName} cancelled.");
        if (fP.isNotEmpty) await ChunkedDownloader.discardPartial(fP);
      } else if (isOutOfSpace(e)) {
        // The finished ranges stay, as in any pause; the half-written files go,
        // for they are never resumed from and there is no room to spare.
        if (fP.isNotEmpty) await _discardHalfWritten(fP);
        _requeue(track);
        _pauseForSpace(e);
      } else {
        final transient = e is SocketException ||
            e is TimeoutException ||
            e is HttpException ||
            (e is DownloadHttpException && (e.status >= 500 || e.status == 429)) ||
            (e is DioException &&
                [
                  DioExceptionType.connectionTimeout,
                  DioExceptionType.sendTimeout,
                  DioExceptionType.receiveTimeout,
                  DioExceptionType.connectionError,
                  DioExceptionType.unknown
                ].contains(e.type));
        onMessage(downloadFailure(track.trackName, e, retries: transient));
        if (transient) {
          // Finished ranges stay on disk: the retry resumes, it does not
          // start over.
          onTransientFailure('Download: ${track.trackName}', () async {
            // Cancelled meanwhile: it stays cancelled.
            if (_pending.containsKey(id)) await _start(track);
          });
        } else {
          _done(id);
          if (fP.isNotEmpty) await ChunkedDownloader.discardPartial(fP);
        }
      }
    } finally {
      // A pause that came too late to stop this one says nothing about the next.
      _pausedIds.remove(id);
      if (_isDownloading.containsKey(id)) {
        _isDownloading.remove(id);
        _downloadProgress.remove(id);
        _downloadCancelTokens.remove(id);
        _lastProgressNotify.remove(id);
        _currentlyDownloadingTracks.removeWhere((t) => t.id == id);
        _concurrentDownloads = max(0, _concurrentDownloads - 1);
      }
      notifyListeners();
      _processQueue();
    }
  }

  Future<void> _discardHalfWritten(String path) async {
    for (final f in ChunkedDownloader.partialFiles(path).toList()) {
      if (!f.path.endsWith('.tmp')) continue;
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  /// Resolves and fetches the song. An expired URL (403/410) is forgotten and
  /// resolved once more; the finished ranges are reused if the new URL is the
  /// same file.
  Future<void> _transfer(Track track, String path, CancelToken cT) async {
    for (var attempt = 0;; attempt++) {
      final resolved = await resolveStreamForTrack(track);
      final url = resolved?.url;
      if (url == null) throw Exception('No downloadable stream found.');
      if (cT.isCancelled) throw const DownloadCancelled();
      // Where the URL says how big the song is, a full phone is told before
      // anything is fetched. The ranges and the joined file exist together.
      final size = ChunkedDownloader.contentLengthFromUrl(Uri.parse(url));
      if (size != null) {
        final have = ChunkedDownloader.partialFiles(path)
            .fold<int>(0, (sum, f) => sum + f.lengthSync());
        await _checkRoom(max(0, 2 * size - have), path);
      }
      try {
        await _downloader.download(
          url: Uri.parse(url),
          path: path,
          userAgent: resolved!.userAgent,
          isCancelled: () => cT.isCancelled,
          onProgress: (received, total) {
            if (total > 0) _setProgress(track.id, received / total);
          },
        );
        return;
      } on DownloadHttpException catch (e) {
        if (!e.expired || attempt >= 1) rethrow;
        onStaleStream?.call(resolved!.streamId ?? track.id);
      }
    }
  }

  Future<String> _downloadArtwork(Track track, CancelToken cT) async {
    if (track.albumArtUrl.isEmpty || !track.albumArtUrl.contains('://')) return '';
    try {
      final aP = await _buildArtDownloadPath(track.id);
      await _dio.download(track.albumArtUrl, aP,
          cancelToken: cT,
          options: Options(receiveTimeout: artworkTimeout));
      return aP;
    } catch (e) {
      if (kDebugMode) debugPrint('DownloadManager: Art download failed: $e');
      return ''; // the network artwork is used instead
    }
  }

  void _setProgress(String id, double value) {
    if (_isDownloading[id] != true) return;
    _downloadProgress[id] = value.clamp(0.0, 1.0);
    final now = DateTime.now();
    final last = _lastProgressNotify[id];
    if (last == null || now.difference(last) >= _progressThrottle || value >= 1) {
      _lastProgressNotify[id] = now;
      _progressTicks.value++;
    }
  }

  void cancelDownload(String trackId) {
    _downloadQueue.removeWhere((t) => t.id == trackId);
    _done(trackId);
    _pausedIds.remove(trackId);
    _downloadCancelTokens[trackId]?.cancel('Cancelled by user.');
    notifyListeners();
  }

  Future<void> deleteDownloadedTrack(String trackId) async {
    final meta = _metadata[trackId];
    if (meta == null) {
      onMessage("Not downloaded.");
      return;
    }
    final fp = meta['filePath'] as String?;
    final ap = meta['artPath'] as String?;
    final tn = (meta['track'] as Track?)?.trackName ?? '?';
    try {
      await stopActiveTrack(trackId);
      if (fp != null) {
        final f = File(fp);
        if (await f.exists()) await f.delete();
      }
      if (ap != null) {
        final af = File(ap);
        if (await af.exists()) await af.delete();
      }
      _metadata.remove(trackId);
      _downloadQueue.removeWhere((t) => t.id == trackId);
      _done(trackId);
      await saveMetadata();
      _invalidateCache();
      onMessage("Removed $tn.");
    } catch (_) {
      onMessage('Failed to delete $tn.');
    } finally {
      notifyListeners();
    }
  }

  Future<bool> isTrackDownloaded(String trackId) async {
    final meta = _metadata[trackId];
    if (meta != null) {
      final p = meta['filePath'] as String?;
      if (p != null && p.isNotEmpty) {
        if (await File(p).exists()) {
          // Also check file size to ensure it's not a corrupt/empty file
          if (await File(p).length() > _minValidFileBytes) {
            return true;
          } else {
            if (kDebugMode) {
              debugPrint("DownloadManager: Found downloaded file for $trackId but it's too small. Treating as missing.");
            }
            await handleMissingFile(trackId, p);
            return false;
          }
        } else {
          await handleMissingFile(trackId, p);
          return false;
        }
      }
    }
    return false;
  }

  Future<String?> getDownloadedTrackPath(String trackId) async {
    if (await isTrackDownloaded(trackId)) {
      return _metadata[trackId]?['filePath'] as String?;
    }
    return null;
  }

  Future<List<Track>> getDownloadedTracks() async {
    // Cached: FutureBuilders call this on every tab re-entry; each uncached
    // call costs one disk stat per downloaded track.
    final cached = _downloadedTracksCache;
    if (cached != null) return cached;
    List<String> missing = [];
    // A copy: downloads finish (and delete) while the files are checked.
    for (var e in _metadata.entries.toList()) {
      final p = e.value['filePath'] as String?;
      if (p == null || !(await File(p).exists())) missing.add(e.key);
    }
    if (missing.isNotEmpty) {
      for (var id in missing) {
        _metadata.remove(id);
      }
      await _saveMetadataInternal();
      _invalidateCache();
      notifyListeners();
    }
    final result = _metadata.values
        .where((m) => m['track'] is Track)
        .map((m) => m['track'] as Track)
        .toList();
    _downloadedTracksCache = result;
    return result;
  }

  Future<void> handleMissingFile(String trackId, String expectedPath) async {
    bool mRem = _metadata.remove(trackId) != null;
    if (mRem) await _saveMetadataInternal();
    _invalidateCache();
    removeLocalTrackByPath(expectedPath);
    if (mRem) notifyListeners();
  }

  void _addToQueue(Track track) {
    if (_isDownloading[track.id] == true ||
        _downloadQueue.any((t) => t.id == track.id) ||
        _metadata.containsKey(track.id)) {
      return;
    }
    _pending.putIfAbsent(track.id, () => track);
    _queueChanged();
    _downloadQueue.add(track);
    onMessage('${track.trackName} queued.');
    notifyListeners();
    _processQueue();
  }

  Future<void> _processQueue() async {
    // Fill every free slot, not one per finished download.
    while (_downloadQueue.isNotEmpty &&
        !isPausedForSpace &&
        !isOffline() &&
        isConnected() &&
        _concurrentDownloads < _maxConcurrent) {
      final t = _downloadQueue.removeAt(0);
      notifyListeners();
      final before = _concurrentDownloads;
      unawaited(_start(t));
      // _start takes its slot only after an await (the downloaded
      // check); stop here rather than overfill, the finishing download calls
      // back in.
      if (_concurrentDownloads == before) break;
    }
  }

  /// Kick the queue: at start, and after connectivity, offline-mode or
  /// lifecycle changes. A queue paused for want of room goes on only if there
  /// is room now.
  void processQueue() {
    if (isPausedForSpace) {
      unawaited(_resumeIfRoom());
    } else {
      _processQueue();
    }
  }

  void pauseAllDownloads({bool clearQueue = false}) {
    final ids = List<String>.from(_downloadCancelTokens.keys);
    for (final id in ids) {
      // Not a user cancel: keep what has been fetched and resume it first.
      if (!clearQueue) _pausedIds.add(id);
      _downloadCancelTokens[id]?.cancel("Downloads paused");
    }
    if (ids.isNotEmpty && kDebugMode) debugPrint("Paused ${ids.length} downloads.");
    if (clearQueue) {
      if (_pending.isNotEmpty) {
        _pending.clear();
        _queueChanged();
      }
      if (_downloadQueue.isNotEmpty) {
        _downloadQueue.clear();
        notifyListeners();
      }
    }
  }

  /// Network downloader — kept internal to the manager. Retries live at the
  /// call sites via [onTransientFailure]; a plain single-pass download with
  /// progress + cancellation is sufficient here because resumable retry is
  /// handled by re-invoking [downloadTrack].
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 10),
      sendTimeout: const Duration(seconds: 30),
    ),
  );
}

/// Resolved stream for a download job.
class ResolvedDownload {
  final String url;
  final String? userAgent;

  /// The id the URL was resolved for (a Spotify song resolves to a YouTube
  /// id), so an expired URL can be forgotten.
  final String? streamId;
  const ResolvedDownload({required this.url, this.userAgent, this.streamId});
}
