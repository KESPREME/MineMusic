// A scripted player and stream resolver, so the provider's playback races can be
// driven step by step.
//
// [FakeAudio] copies the one behaviour of just_audio that matters here: stop()
// releases the decoders but KEEPS the queue and the current index, so hasNext
// stays true on a stopped player and a seek on it still moves the index.

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/home/home_charts.dart';
import 'package:music_streaming_app/services/audio_service.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';
import 'package:music_streaming_app/services/playback/playback_recovery.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';

class FakeAudio extends Fake implements AudioService {
  final List<String> window = <String>[];
  int index = 0;
  bool playing = false;
  bool loaded = false;

  /// What the listener can hear, or null.
  String? get audible => playing && window.isNotEmpty ? window[index] : null;

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _state = StreamController<PlayerState>.broadcast();
  final _window = StreamController<String?>.broadcast();
  final _next = StreamController<void>.broadcast();
  final _previous = StreamController<void>.broadcast();

  @override
  Stream<Duration> get onPositionChanged => _position.stream;
  @override
  Stream<Duration> get onDurationChanged => _duration.stream;
  @override
  Stream<bool> get onPlaybackStateChanged => _playing.stream;
  @override
  Stream<PlayerState> get playerStateStream => _state.stream;
  @override
  Stream<String?> get windowIndexStream => _window.stream;
  @override
  Stream<void> get onSkipToNext => _next.stream;
  @override
  Stream<void> get onSkipToPrevious => _previous.stream;
  @override
  Future<IndexedAudioSource?> Function(String songId,
      {required bool fileFailed})? freshSource;
  @override
  void Function(String songId, RecoveryStop why)? onRecoveryStopped;
  @override
  VoidCallback? onIncomingDeckError;
  int abandoned = 0;
  @override
  void abandonRecovery() => abandoned++;

  @override
  VoidCallback? beforeTransport;
  @override
  VoidCallback? engineEvent;

  void _setPlaying(bool value) {
    playing = value;
    _playing.add(value);
  }

  /// Songs whose source cannot be built (a full disk, a bad path).
  final Set<String> unbuildable = <String>{};

  /// Songs whole in the stream cache.
  final Set<String> cached = <String>{};

  /// Songs whose source was built from a file, not a link.
  final Set<String> fromFile = <String>{};

  @override
  Future<IndexedAudioSource?> buildSource({
    String? url,
    bool isLocal = false,
    Map<String, String>? headers,
    String? title,
    String? artist,
    String? artUri,
    String? id,
    bool cacheWrites = true,
  }) async {
    if (unbuildable.contains(id)) throw const FileSystemException('no space');
    if (isLocal) fromFile.add(id!);
    if (!isLocal) fromFile.remove(id);
    return AudioSource.uri(Uri.parse('http://fake/$id'),
        tag: MediaItem(id: id!, title: title ?? ''));
  }

  String _idOf(AudioSource s) =>
      ((s as IndexedAudioSource).tag as MediaItem).id;

  /// The next playSources is ready only when this is done, as a player that is
  /// still filling up; it has asked for its start by then.
  Completer<void>? readyGate;

  /// Where the last playSources was told to start, and the seeks since.
  Duration? startedAt;
  final List<Duration> seeks = <Duration>[];

  @override
  Future<void> playSources(
    List<AudioSource> sources, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    String? title,
    String? artist,
    String? artUri,
    String? id,
    Future<bool>? confirm,
  }) async {
    if (confirm != null && !await confirm) throw const LinkRefused();
    startedAt = initialPosition;
    seeks.clear();
    await readyGate?.future;
    window
      ..clear()
      ..addAll(sources.map(_idOf));
    index = initialIndex;
    loaded = true;
    if (!isLoading || loadWanted) _setPlaying(true);
    _window.add(window[index]);
  }

  @override
  Future<void> playLocalFile(
    String filePath, {
    String? title,
    String? artist,
    String? artUri,
    String? id,
    bool hasPrevious = false,
    bool hasNext = false,
  }) async {
    window
      ..clear()
      ..add(id ?? filePath);
    index = 0;
    loaded = true;
    if (!isLoading || loadWanted) _setPlaying(true);
  }

  @override
  Future<void> appendWindow(List<AudioSource> sources) async =>
      window.addAll(sources.map(_idOf));

  @override
  Future<void> insertWindowAt(int at, AudioSource source) async {
    final i = at.clamp(0, window.length);
    window.insert(i, _idOf(source));
    if (i <= index && window.length > 1) index++;
  }

  @override
  List<String?> get windowTrackIds => List<String?>.of(window);
  @override
  String? get currentWindowId => window.isEmpty ? null : window[index];
  @override
  String? get nextWindowTrackId =>
      index + 1 < window.length ? window[index + 1] : null;
  @override
  int get windowIndex => window.isEmpty ? -1 : index;
  @override
  bool get hasNextInWindow => index + 1 < window.length;
  @override
  bool get hasPreviousInWindow => window.isNotEmpty && index > 0;
  @override
  bool get hasLoadedSource => loaded;
  @override
  Duration? currentDuration;

  @override
  Future<void> seekToNextInWindow() async {
    if (!hasNextInWindow) return;
    index++;
    _window.add(window[index]);
  }

  @override
  Future<void> seekToPreviousInWindow() async {
    if (!hasPreviousInWindow) return;
    index--;
    _window.add(window[index]);
  }

  @override
  Future<bool> advanceIntoWindow() async {
    if (!hasNextInWindow) return false;
    await seekToNextInWindow();
    _setPlaying(true);
    return true;
  }

  /// The next stop() takes effect at once but answers only when this does, as
  /// the platform's answer can.
  Completer<void>? stopGate;

  @override
  Future<void> stop() async {
    released++;
    loaded = false; // the queue and index stay, as in just_audio
    _setPlaying(false);
    final gate = stopGate;
    stopGate = null;
    if (gate != null) await gate.future;
  }

  /// How often the sound was cut with the player kept, and given up.
  int silenced = 0, released = 0;

  @override
  Future<void> silence() async {
    silenced++;
    _setPlaying(false); // still loaded, as a paused player is
    final gate = stopGate;
    stopGate = null;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> pause() async {
    if (isLoading) loadWanted = false;
    _setPlaying(false);
  }

  @override
  Future<void> resume() async {
    if (isLoading) {
      loadWanted = true;
    } else if (loaded) {
      _setPlaying(true);
    }
  }

  /// The song on its way, as the service holds it.
  String? coming;

  /// The song the session is held on after it could not be loaded.
  String? held;

  @override
  bool get isLoading => coming != null;
  @override
  bool loadWanted = false;
  @override
  VoidCallback? onLoadWishChanged;

  @override
  void beginLoad({
    required String id,
    required String title,
    required String artist,
    String? artUri,
    Duration? duration,
  }) {
    held = null;
    if (coming == id) return;
    coming = id;
    loadWanted = true;
  }

  @override
  void endLoad() {
    coming = null;
    held = null;
  }

  @override
  void holdSong({
    required String id,
    required String title,
    required String artist,
    String? artUri,
  }) {
    coming = null;
    held = id;
  }

  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);
  @override
  Future<void> setSkipSilence(bool enabled) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> setPitch(double pitch) async {}
  @override
  Future<void> setVolume(double volume) async {}
  /// The player loops the current item.
  bool repeatOne = false;
  @override
  Future<void> applyRepeatMode({required bool repeatOne}) async =>
      this.repeatOne = repeatOne;

  @override
  Future<void> dropWindowAfter(String id) async {
    var keep = window.indexOf(id, index);
    if (keep < 0) keep = index;
    if (keep + 1 < window.length) window.removeRange(keep + 1, window.length);
  }

  // What the transition engine looks at.
  @override
  double get speed => 1.0;
  @override
  bool get activePlaying => playing;
  @override
  Duration? get activeDuration => currentDuration;
  @override
  Duration activePosition = Duration.zero;
  double gain = 1.0;
  @override
  void setDeckGains({required double active, required double standby}) =>
      gain = active;
  @override
  Future<String?> cachedAudioFile(String id) async =>
      cached.contains(id) ? '/cache/$id.m4a' : null;
  @override
  Future<void> dropCachedAudio(String id) async => cached.remove(id);
  @override
  void dispose() {}

  /// The player has run off the end of what it holds.
  void reportCompleted() =>
      _state.add(PlayerState(true, ProcessingState.completed));

  /// Pushes what the player would report on its own.
  void reportPosition(Duration d) => _position.add(d);
  void reportDuration(Duration d) => _duration.add(d);

  /// The player names the item it is on.
  void reportItem(String id) => _window.add(id);

  /// The next button of the notification or the lock screen.
  void pressNext() => _next.add(null);

  /// The song reaches its end, as the player takes it: looped, on to the next
  /// item, or finished.
  Future<void> endSong() async {
    _duration.add(const Duration(seconds: 200));
    _position.add(const Duration(seconds: 200));
    await Future<void>.delayed(Duration.zero);
    if (repeatOne) return;
    if (hasNextInWindow) {
      index++;
      _window.add(window[index]);
    } else {
      reportCompleted();
    }
  }
}

/// A stream resolver the test answers by hand: nothing resolves until [finish].
class FakeResolver {
  final Map<String, Completer<LegResult?>> _pending = {};

  /// Every song a link was asked for, in order.
  final List<String> asked = <String>[];
  final Set<String> ready = <String>{};
  final Set<String> failed = <String>{};

  late final StreamResolutionService service = StreamResolutionService(
    legs: [
      (r) {
        asked.add(r.videoId);
        if (ready.contains(r.videoId)) return Future.value(_result(r.videoId));
        if (failed.contains(r.videoId)) return Future.value();
        return (_pending[r.videoId] ??= Completer<LegResult?>()).future;
      }
    ],
    validate: (_, __) async => true,
    failureThreshold: 1000,
  );

  LegResult _result(String id) =>
      LegResult(url: 'http://stream/$id', source: 'fake');

  /// Answers that there is no stream for [id].
  void fail(String id) {
    failed.add(id);
    _pending.remove(id)?.complete(null);
  }

  /// Answers the request for [id], whether it has been made yet or not.
  void finish(String id) {
    ready.add(id);
    _pending.remove(id)?.complete(_result(id));
  }
}

/// An InnerTube that knows nothing, except what a test overrides.
class QuietInnerTube extends Fake implements InnerTubeService {
  @override
  Future<String?> connectionCountry() async => detectedCountry;

  @override
  String? get detectedCountry => null;
  @override
  Future<void> warmUp() async {}
  @override
  void forgetPlaybackSession() {}
  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) async =>
      <Track>[];
  @override
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async =>
      <Track>[];
  @override
  Future<List<Track>> getTrendingTracks({int limit = 20}) async => <Track>[];
  @override
  Future<HomeCharts> getHomeChart({
    required String? country,
    List<String>? languages,
    bool includeCurrent = false,
  }) async => HomeCharts(songs: await getTrendingTracks(limit: 100));
  @override
  Future<List<Track>> getHomeTracks({int limit = 20}) async => <Track>[];
  @override
  Future<List<Track>> getNewReleases({int limit = 24}) async => <Track>[];
  @override
  Future<Track?> fetchTrackLinks(String videoId) async => null;
}

/// An eleven-character id, like YouTube's.
String videoId(String name) => 'vid_${name.padRight(7, '_')}';

Track song(String name, {int? durationMs = 200000}) => Track(
      id: videoId(name),
      trackName: 'Song $name',
      artistName: 'Artist $name',
      albumName: 'Album $name',
      previewUrl: '',
      durationMs: durationMs,
      source: 'youtube',
    );

/// The plugin channels a playTrack touches.
void mockPlaybackChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => <String>['wifi']);
}

/// Lets the provider's init and unawaited work run.
Future<void> settle([int ms = 50]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Waits for [condition], however long a busy machine takes over it. Fails
/// naming [what] when it never comes.
Future<void> waitUntil(bool Function() condition, String what,
    {Duration limit = const Duration(seconds: 15)}) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > limit) fail('Waited $limit for: $what');
    await settle(10);
  }
}

/// [waitUntil] in a widget test: frames go on, and so does real work.
Future<void> pumpUntil(WidgetTester tester, Finder finder,
    {Duration limit = const Duration(seconds: 10)}) async {
  final clock = Stopwatch()..start();
  while (finder.evaluate().isEmpty) {
    if (clock.elapsed > limit) fail('Waited $limit for: $finder');
    await tester.runAsync(() => settle(5));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
