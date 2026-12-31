// lib/services/audio_service.dart
import 'dart:async';
import 'dart:io';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'equalizer_service.dart';
import 'playback/decks.dart';
import 'playback/mine_audio_handler.dart';
import 'playback/playback_recovery.dart';
import 'transition/native_mix_port.dart' show kAutomixNative, kAutomixDump;
import 'transition/native_mixer.dart';
import 'package:audio_session/audio_session.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import '../services/network_service.dart';
import '../core/constants/user_agents.dart';
import 'audio_proxy/audio_proxy_server.dart' show PrefetchOutcome, HeadFetch, HeadOutcome;
import 'audio_proxy/isolate_audio_proxy.dart';
import 'innertube/innertube_service.dart';


/// The link a song was loaded with failed its check: nothing was played.
class LinkRefused implements Exception {
  const LinkRefused();

  @override
  String toString() => 'LinkRefused';
}

class AudioService {
  /// The pair of decks. [_audioPlayer] is whichever one is the session deck
  /// right now; every call below that said "the player" still means that one.
  late final DeckPair _decks;
  AudioPlayer get _audioPlayer => _decks.active;
  late final bool _enableEqualizer;

  /// AutoMix v2's native mixer is on (--dart-define=AUTOMIX_NATIVE=true). Everything this guards
  /// is inert when it is off: the player, its streams and its transports are then exactly what
  /// they were before the native mixer existed.
  late final bool _nativeMix;
  bool get nativeMix => _nativeMix;

  /// Streamed audio bytes come through this isolate, not through just_audio's
  /// Dart proxy on the UI isolate. Null when [kIsolateAudioProxy] is off.
  late final IsolateAudioProxy? _proxy;
  
  final NetworkService _networkService = NetworkService();
  bool _isInitialized = false;

  /// The in-flight session configuration, shared so it only ever runs once.
  Future<void>? _sessionInitFuture;

  // The equalizer is not part of this player: it is a native effect attached to
  // each deck's audio session (see EqualizerService / EqualizerChannel.java), so
  // a device that cannot create it can never affect play() or pause().
  // Subscription management for proper cleanup
  final List<StreamSubscription> _subscriptions = [];

  Directory? _audioCacheDir;
  Future<Directory> _getAudioCacheDir() async {
    if (_audioCacheDir != null) return _audioCacheDir!;
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/audio_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _audioCacheDir = dir;
    return dir;
  }

  /// The media session's artwork URI: a URL as it is, a file path as `file://`
  /// (`Uri.parse('/storage/…')` has no scheme, and the notification drops it).
  static Uri? _artUri(String? art) {
    if (art == null || art.isEmpty) return null;
    return art.contains('://') ? Uri.parse(art) : Uri.file(art);
  }

  /// The finished cache file of [id], or null. A song that has been played (or
  /// is playing and fully buffered) is already on disk; analysis reads that
  /// instead of fetching the song a second time. Same completeness rule as
  /// [buildSource]: the cache only gets its final name when it is whole.
  Future<String?> cachedAudioFile(String id) async {
    try {
      final dir = await _getAudioCacheDir();
      final sanitizedId = id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
      final file = File('${dir.path}/audio_$sanitizedId.m4a');
      if (await file.exists() && (await file.length()) > 100000) return file.path;
    } catch (_) {}
    return null;
  }

  /// Removes [id]'s cache file: one the player cannot open would be picked up
  /// for ever. Only the cache, never a download or the listener's own file.
  Future<void> dropCachedAudio(String id) async {
    final path = await cachedAudioFile(id);
    if (path == null) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }

  /// Where [id]'s finished cache file belongs (it may not exist yet).
  Future<String?> audioCachePathFor(String id) async {
    try {
      final dir = await _getAudioCacheDir();
      final sanitizedId = id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
      return '${dir.path}/audio_$sanitizedId.m4a';
    } catch (_) {
      return null;
    }
  }

  /// Downloads [id]'s song into the cache file now, through the byte proxy, instead of
  /// when the player first asks for it (ExoPlayer prepares the next queue item late). The
  /// song must be one the player's window already holds. Returns the finished file, or
  /// null when the song is not registered, the proxy is off, or it did not finish within
  /// [timeout]. A download that outlives the timeout still completes: it is the same one
  /// the player's request would have started.
  Future<String?> prefetchAudio(String id,
          {Duration timeout = const Duration(seconds: 40)}) async =>
      (await prefetchAudioDetailed(id, timeout: timeout)).file;

  /// [prefetchAudio], saying how it ended ([AudioPrefetch.why]: `cached`, `done`, `unregistered`,
  /// `failed`, `timeout`, `no_proxy`). A song the proxy has no registration for (the window has not
  /// built it, or the registration was pruned) is registered from [resolveUpstream] (the url and
  /// headers the window would have resolved) and fetched anyway, when that is given.
  Future<AudioPrefetch> prefetchAudioDetailed(
    String id, {
    Duration timeout = const Duration(seconds: 40),
    Future<({String url, Map<String, String>? headers})?> Function()? resolveUpstream,
  }) async {
    final done = await cachedAudioFile(id);
    if (done != null) return AudioPrefetch(done, 'cached');
    final proxy = _proxy;
    final path = await audioCachePathFor(id);
    if (proxy == null || path == null) return const AudioPrefetch(null, 'no_proxy');
    final clock = Stopwatch()..start();

    // null: the time ran out (the download goes on, and the player's request would share it).
    Future<PrefetchOutcome?> once() => proxy
        .prefetchOutcome(path)
        .then<PrefetchOutcome?>((o) => o)
        .timeout(
          timeout > clock.elapsed ? timeout - clock.elapsed : Duration.zero,
          onTimeout: () => null,
        );

    var outcome = await once();
    if (outcome == PrefetchOutcome.unregistered && resolveUpstream != null) {
      final upstream = await resolveUpstream();
      if (upstream == null || upstream.url.isEmpty) return const AudioPrefetch(null, 'unregistered');
      final registered = await proxy.register(
        url: upstream.url,
        headers: _upstreamHeaders(upstream.url, upstream.headers),
        cachePath: path,
      );
      if (registered == null) return const AudioPrefetch(null, 'no_proxy');
      outcome = await once();
    }
    return switch (outcome) {
      PrefetchOutcome.done => AudioPrefetch(await cachedAudioFile(id), 'done'),
      PrefetchOutcome.unregistered => const AudioPrefetch(null, 'unregistered'),
      PrefetchOutcome.unavailable => const AudioPrefetch(null, 'no_proxy'),
      PrefetchOutcome.failed => const AudioPrefetch(null, 'failed'),
      null => const AudioPrefetch(null, 'timeout'),
    };
  }

  /// The first [wantMs] of [id]'s song as a file of its own (`<cache>.head`, see
  /// [IsolateAudioProxy.fetchHead]), fetched now with Range requests instead of the whole song: what a
  /// native mix needs from the incoming song, long before the player would have it. A song whose complete
  /// cache file exists answers with that file. [AudioHeadPrefetch.why]: `done`, `whole`, `no_range` (the host
  /// ignores Range: the caller fetches the whole file), `unregistered`, `failed`, `timeout`, `no_proxy`.
  /// Registers the song from [resolveUpstream] when the proxy does not know it, as [prefetchAudioDetailed] does.
  Future<AudioHeadPrefetch> prefetchHeadDetailed(
    String id, {
    required int wantMs,
    required int durationMs,
    Duration timeout = const Duration(seconds: 40),
    Future<({String url, Map<String, String>? headers})?> Function()? resolveUpstream,
  }) async {
    final whole = await cachedAudioFile(id);
    if (whole != null) {
      return AudioHeadPrefetch(whole, 'whole', const HeadFetch(HeadOutcome.whole, ranged: true));
    }
    final proxy = _proxy;
    final path = await audioCachePathFor(id);
    if (proxy == null || path == null) return const AudioHeadPrefetch(null, 'no_proxy', null);
    final clock = Stopwatch()..start();

    Future<HeadFetch?> once() => proxy
        .fetchHead(path, wantMs: wantMs, durationMs: durationMs)
        .then<HeadFetch?>((r) => r)
        .timeout(
          timeout > clock.elapsed ? timeout - clock.elapsed : Duration.zero,
          onTimeout: () => null,
        );

    var got = await once();
    if (got != null && got.outcome == HeadOutcome.unregistered && resolveUpstream != null) {
      final upstream = await resolveUpstream();
      if (upstream == null || upstream.url.isEmpty) return const AudioHeadPrefetch(null, 'unregistered', null);
      final registered = await proxy.register(
        url: upstream.url,
        headers: _upstreamHeaders(upstream.url, upstream.headers),
        cachePath: path,
      );
      if (registered == null) return const AudioHeadPrefetch(null, 'no_proxy', null);
      got = await once();
    }
    if (got == null) return const AudioHeadPrefetch(null, 'timeout', null);
    return switch (got.outcome) {
      HeadOutcome.done => AudioHeadPrefetch('$path.head', 'done', got),
      HeadOutcome.whole => AudioHeadPrefetch(await cachedAudioFile(id), 'whole', got),
      HeadOutcome.noRange => AudioHeadPrefetch(null, 'no_range', got),
      HeadOutcome.unregistered => AudioHeadPrefetch(null, 'unregistered', got),
      HeadOutcome.unavailable => AudioHeadPrefetch(null, 'no_proxy', got),
      HeadOutcome.failed => AudioHeadPrefetch(null, 'failed', got),
    };
  }

  @visibleForTesting
  int audioCacheBudgetBytes = 350 * 1024 * 1024;

  DateTime? _lastAudioPrune;
  Future<void> _pruneAudioCacheIfNeeded() async {
    final now = DateTime.now();
    if (_lastAudioPrune != null &&
        now.difference(_lastAudioPrune!) < const Duration(minutes: 5)) {
      return;
    }
    _lastAudioPrune = now;
    try {
      final dir = await _getAudioCacheDir();
      if (!await dir.exists()) return;
      final entities = await dir.list().toList();
      final files = entities.whereType<File>().toList();
      int totalBytes = 0;
      final fileStats = <File, DateTime>{};
      for (final f in files) {
        try {
          final stat = await f.stat();
          totalBytes += stat.size;
          fileStats[f] = stat.modified;
        } catch (_) {}
      }
      // The budget for cached audio streams (350 MB); trimmed to 5/7 of it.
      if (totalBytes > audioCacheBudgetBytes) {
        // A song loaded or queued in a player reads its file when it gets there.
        final held = [
          for (final player in [_audioPlayer, _decks.standbyIfAny].nonNulls)
            for (final source in player.sequence)
              if (source.tag case final MediaItem item)
                'audio_${item.id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_')}.'
        ];
        files.sort((a, b) =>
            (fileStats[a] ?? DateTime(2000)).compareTo(fileStats[b] ?? DateTime(2000)));
        for (final f in files) {
          if (totalBytes <= audioCacheBudgetBytes * 5 ~/ 7) break;
          if (held.any(f.uri.pathSegments.last.startsWith)) continue;
          try {
            final len = await f.length();
            await f.delete();
            totalBytes -= len;
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  // Streams
  //
  // These are cached rather than computed in the getter. A `.map(...)` call
  // produces a NEW Stream instance every time, and `StreamBuilder` compares
  // the incoming stream by identity — so an uncached getter makes every
  // position/duration StreamBuilder in the app (now playing x2, lyrics,
  // mini player, progress bar) cancel and re-subscribe on *every* rebuild.
  //
  // They are relays (see decks.dart): stable streams that follow whichever deck
  // is the session deck, so a crossfade handoff is invisible to every listener.
  // Cached as fields for the reason above - a getter that built a new stream
  // each call would resubscribe every StreamBuilder on every rebuild.
  final DeckRelay<Duration> _positionRelay = DeckRelay<Duration>();
  final DeckRelay<Duration?> _durationRelay = DeckRelay<Duration?>(replay: true);
  final DeckRelay<bool> _playingRelay = DeckRelay<bool>(replay: true);
  final DeckRelay<PlayerState> _stateRelay = DeckRelay<PlayerState>(replay: true);
  final DeckRelay<ProcessingState> _processingRelay =
      DeckRelay<ProcessingState>(replay: true);
  final DeckRelay<double> _volumeRelay = DeckRelay<double>(replay: true);
  final DeckRelay<int?> _indexRelay = DeckRelay<int?>(replay: true);
  final DeckRelay<PlaybackEvent> _eventRelay = DeckRelay<PlaybackEvent>();

  /// Points every relay at [p]. Called once at start and again at each handoff.
  void _attachFeeds(AudioPlayer p) {
    if (_nativeMix) {
      // The item that follows a native mix is clipped to start where the mix left the song, so
      // its own clock starts at 0 there: the listener's clock is the song's.
      _positionRelay.follow(p.positionStream.map((d) => d + _clipOffsetOf(p)));
      _durationRelay.follow(p.durationStream.map((d) => d == null ? null : d + _clipOffsetOf(p)));
    } else {
      _positionRelay.follow(p.positionStream);
      _durationRelay.follow(p.durationStream);
    }
    _playingRelay.follow(p.playingStream);
    _stateRelay.follow(p.playerStateStream);
    _processingRelay.follow(p.processingStateStream);
    _volumeRelay.follow(p.volumeStream);
    _indexRelay.follow(p.currentIndexStream);
    _eventRelay.follow(p.playbackEventStream);
  }

  // While a failed song is held, the player's clock is not the song's.
  late final Stream<Duration> onPositionChanged =
      _positionRelay.stream.where((_) => !_recovery.holding);
  late final Stream<Duration> onDurationChanged = _durationRelay.stream
      .where((_) => !_recovery.holding)
      .map((duration) => duration ?? Duration.zero);
  late final Stream<bool> onPlaybackStateChanged = _playingRelay.stream;
  late final Stream<PlayerState> playerStateStream = _stateRelay.stream;
  late final Stream<bool> onPlaybackComplete = _processingRelay.stream
      .map((state) => state == ProcessingState.completed);
  late final Stream<double> onVolumeChanged = _volumeRelay.stream;

  /// What the listener set. The decks' own volumes are this times a fade gain.
  double _userVolume = 1.0;
  double get volume => _userVolume;

  // --- A2.0 measurement baseline ---
  //
  // Time from asking for a track to the first non-zero position. This is the
  // only number that settles whether any of the window work actually helped,
  // so it is measured rather than inferred.
  int? _playRequestedAtMs;
  int? _startLatencyMs;

  void _markPlayRequested() {
    _playRequestedAtMs = DateTime.now().millisecondsSinceEpoch;
    _startLatencyMs = null;
  }

  /// How long the most recent track took to produce its first audio sample.
  int? get lastStartLatencyMs => _startLatencyMs;

  /// Buffer health of the current track, for the same reason.
  Duration get bufferedPosition => _nativeMix
      ? _audioPlayer.bufferedPosition + _clipOffsetOf(_audioPlayer)
      : _audioPlayer.bufferedPosition;

  /// Identifiers of the tracks in the player window, index-aligned.
  ///
  /// Kept in step with [playSources]/[appendWindow]. The player's own
  /// `sequence` is authoritative; this is the mirror the provider reconciles
  /// against so it never has to guess what is loaded.
  List<String?> _windowTracks = [];

  /// True when a source is loaded in the player (not idle). Used by the
  /// provider to distinguish paused-with-source from stopped.
  /// A song that failed and is being brought back still counts as loaded.
  bool get hasLoadedSource =>
      _recovery.holding ||
      _audioPlayer.processingState != ProcessingState.idle;

  // Navigation Streams
  final _onSkipToNextController = StreamController<void>.broadcast();
  Stream<void> get onSkipToNext => _onSkipToNextController.stream;

  final _onSkipToPreviousController = StreamController<void>.broadcast();
  Stream<void> get onSkipToPrevious => _onSkipToPreviousController.stream;

  // ── Playback errors: see playback/playback_recovery.dart ──────────────────

  /// Builds a fresh source for the song whose current one failed, or null when
  /// there is none. [fileFailed]: what failed was a file on this device.
  Future<IndexedAudioSource?> Function(String songId,
      {required bool fileFailed})? freshSource;

  /// Recovery gave a song up (and, unless it is only unplayable, paused).
  void Function(String songId, RecoveryStop why)? onRecoveryStopped;

  /// The deck or window item being made ready for a mix failed.
  VoidCallback? onIncomingDeckError;

  /// The listener has asked for another song: leave the failed one alone.
  void abandonRecovery() => _recovery.cancel(forget: false);

  late final PlaybackRecovery _recovery =
      PlaybackRecovery(_RecoveryAdapter(this));
  late final Future<int> Function(Uri url, Map<String, String> headers) _probeUrl;
  late final bool Function() _isConnected;
  late final Stream<bool> _connectivity;

  // ── A song on its way ─────────────────────────────────────────────────────
  //
  // Between the tap and the first sample the player holds nothing of the new
  // song, so what the listener wants of it (to hear it, or not) is kept here,
  // where the buttons, the headset and audio focus all arrive. The media
  // session shows that song meanwhile.

  MediaItem? _coming;
  bool _comingWanted = false;

  /// [_coming] could not be loaded: it is shown, paused, and nothing loads.
  bool _comingFailed = false;

  bool get isLoading => _coming != null && !_comingFailed;

  /// Whether the loading song starts when it arrives.
  bool get loadWanted => _comingWanted;

  /// The system (audio focus, headphones) changed [loadWanted].
  VoidCallback? onLoadWishChanged;

  /// A song has been asked for. It starts when it arrives unless it is paused
  /// meanwhile. Asked again for the song already coming, the pause stays.
  void beginLoad({
    required String id,
    required String title,
    required String artist,
    String? artUri,
    Duration? duration,
  }) {
    if (isLoading && _coming!.id == id) return;
    _coming = MediaItem(
        id: id,
        title: title,
        artist: artist,
        artUri: _artUri(artUri),
        duration: duration);
    _comingWanted = true;
    _comingFailed = false;
    _publishSession();
  }

  /// The player has the song, or nothing is to be loaded after all.
  void endLoad() {
    if (_coming == null) return;
    _coming = null;
    _comingFailed = false;
    _publishMedia();
    _publishSession();
  }

  /// The song could not be loaded: the session stays on it, paused, so that its
  /// Play button tries again.
  void holdSong({
    required String id,
    required String title,
    required String artist,
    String? artUri,
  }) {
    _coming = MediaItem(
        id: id, title: title, artist: artist, artUri: _artUri(artUri));
    _comingWanted = false;
    _comingFailed = true;
    _publishSession();
  }

  void _setLoadWish(bool wanted) {
    if (!isLoading || _comingWanted == wanted) return;
    _comingWanted = wanted;
    _publishSession();
  }

  /// [_sourceEpoch] of the window that loaded. Errors before that belong to
  /// whoever is loading it: [playSources] throws them.
  int _loadedEpoch = -1;

  /// Play was pressed on a held song; the player is not playing yet.
  bool _resumeWanted = false;

  /// The standby deck carries the incoming song of a mix.
  bool _incomingOnStandby = false;

  /// The song and position last heard, for when the player forgets.
  (String, Duration)? _heard;

  /// Builds the audio effects pipeline for a device.
///
/// The Equalizer is **opt-in** and off by default, because on a device that
/// reports no equalizer capability it takes playback down with it.
///
/// `AudioEffect._activate` runs every time audio becomes active and the Android
/// equalizer's implementation reads its band count from the platform at that
/// moment. Where the platform could not create the effect - the effect object is
/// null, which several OEM builds report as
/// `AudioEffect ... id: -1 status 0 enabled 0` - that read throws and the
/// exception surfaces as a PlatformException out of `play()` and out of
/// `pause()`. Nothing on the Dart side can guard it: `_activate` is
/// library-private, so it cannot be overridden from another package.
///
/// The effect is also not reachable: the settings tile says "coming soon", and
/// `eq_enabled` defaults to false. So the pipeline was carrying an effect that
/// nothing asked for, that nothing could turn off, and that made every track
/// unplayable on affected hardware.
///
/// Pass `enableEqualizer: true` once there is a working surface for it AND the
/// device has been found to support it.
List<AndroidAudioEffect> _buildAndroidAudioEffects({
  required bool enableEqualizer,
}) {
  final effects = <AndroidAudioEffect>[];
  if (enableEqualizer) effects.add(AndroidEqualizer());
  // No loudness enhancer. One used to ride in this pipeline, but it was a
  // fresh instance nothing held a reference to, so nothing could ever enable
  // it: it only cost a native effect attached to the audio session for the life
  // of the player. An attached effect is also exactly what stops Android from
  // offloading decode to the low-power DSP, which this player asks for below.
  return effects;
}

  AudioService({
    bool enableEqualizer = false,
    @visibleForTesting IsolateAudioProxy? audioProxy,
    @visibleForTesting bool nativeMix = kAutomixNative,
    @visibleForTesting
    Future<int> Function(Uri url, Map<String, String> headers)? probeUrl,
    @visibleForTesting bool Function()? isConnected,
    @visibleForTesting Stream<bool>? connectivity,
  }) {
    _nativeMix = nativeMix;
    _probeUrl = probeUrl ?? _probeStatus;
    _isConnected = isConnected ?? () => _networkService.isConnected;
    _connectivity = connectivity ?? _networkService.onConnectivityChanged;
    _enableEqualizer = enableEqualizer;
    _proxy = kIsolateAudioProxy ? (audioProxy ?? IsolateAudioProxy()) : null;
    _decks = DeckPair(_newPlayer);
    _attachFeeds(_decks.active);

    _initAudioSession();
    _measureStartLatency();
    _emitWindowIndex();
    _bindSession();
    _watchPlayback();
  }

  /// One deck, configured the way the single player always was.
  AudioPlayer _newPlayer() => _watchErrors(_withSessionReport(AudioPlayer(
        audioPipeline: AudioPipeline(
          androidAudioEffects:
              _buildAndroidAudioEffects(enableEqualizer: _enableEqualizer),
        ),
        // Errors are [PlaybackRecovery]'s to answer. The player's own answer
        // is to skip to the next song, which threw a song away for an expired
        // link or a lost network.
        maxSkipsOnError: 0,
        // Offload decode to the low-power audio DSP. This is the single largest
        // battery win available on Android, and the guards keep it from fighting
        // the rest of the pipeline: gapless must still be possible (a device
        // that cannot do gapless under offload will not engage it), and a speed
        // or pitch change forces it back to the full decoder.
        androidAudioOffloadPreferences: AndroidAudioOffloadPreferences(
          audioOffloadMode: AndroidAudioOffloadMode.enabled,
          isGaplessSupportRequired: true,
          isSpeedChangeSupportRequired: false,
        ),
        // Prepare each windowed item just in time before it is reached. This is
        // what makes the window seam-free; setting it false defeats the point.
        useLazyPreparation: true,
        audioLoadConfiguration: const AudioLoadConfiguration(
          androidLoadControl: AndroidLoadControl(
            // Once loading has stopped (a seek inside a song that is all here), it does
            // not start again until less than this is left. At 1 s the NEXT song was not
            // even opened until the last second of this one: after a mix, whose song
            // the player still has to cross, that was heard as seconds of silence. Longer
            // than the longest mix and what may be left of the song behind it.
            minBufferDuration: Duration(seconds: 60),
            // Far beyond any single track. Latency comes from bytes being on
            // disk before the track is reached, not from a smaller threshold,
            // so the thresholds below stay aggressive. Duration is set past any
            // song so the byte ceiling is the only binding constraint.
            maxBufferDuration: Duration(minutes: 15),
            bufferForPlaybackDuration: Duration(milliseconds: 200),
            bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 800),
            prioritizeTimeOverSizeThresholds: true,
            // History only as far as the seek people actually make: nudging
            // back a few seconds for a lyric. Wider than this and the back
            // buffer competes with read-ahead for the same byte ceiling.
            backBufferDuration: Duration(seconds: 30),
          ),
          darwinLoadControl: DarwinLoadControl(
            preferredForwardBufferDuration: Duration(seconds: 15),
            automaticallyWaitsToMinimizeStalling: false,
          ),
        ),
      )));

  AudioPlayer _watchErrors(AudioPlayer player) {
    _subscriptions
        .add(player.errorStream.listen((e) => _onDeckError(player, e)));
    return player;
  }

  /// Tells the equalizer which Android audio session each deck plays in, so its
  /// effects follow the audio - both decks of a crossfade, and any deck created
  /// later. The ids arrive with playback events and never exist before a source
  /// is loaded, which is why this is a stream and not a read.
  ///
  /// Reports only; nothing here can affect playback, and the equalizer ignores
  /// it entirely while it is off.
  AudioPlayer _withSessionReport(AudioPlayer player) {
    void report(int? id) {
      try {
        EqualizerService().reportSession(player, id);
      } catch (_) {}
    }

    report(player.androidAudioSessionId);
    _subscriptions.add(player.androidAudioSessionIdStream.listen(report));
    return player;
  }

  /// Errors from a deck that is neither the session deck nor being readied for
  /// a mix (the tail of a crossfade) change nothing.
  void _onDeckError(AudioPlayer deck, PlayerException error) {
    if (identical(deck, _decks.active)) {
      if (_loadedEpoch != _sourceEpoch) return;
      if (kDebugMode) debugPrint('AudioService: player error $error');
      // An armed native mix has the incoming song in this window, and the
      // error does not say which item it was: give the mix up.
      final clip = _nativeClip;
      if (clip != null && !identical(_currentItem, clip.clipped)) {
        onIncomingDeckError?.call();
      }
      beforeTransport?.call();
      _recovery.onError(code: error.code, message: error.message);
    } else if (identical(deck, _decks.standbyIfAny) && _incomingOnStandby) {
      _incomingOnStandby = false;
      if (kDebugMode) debugPrint('AudioService: incoming deck error $error');
      onIncomingDeckError?.call();
    }
  }

  /// The song being put in front of the current one, until the player has moved
  /// its index past it. Its list has the song at once, its index follows with
  /// the platform's answer: read together meanwhile, they name the song in front.
  AudioSource? _putInFront;

  /// The index of the current song without it.
  int _indexBefore = -1;

  /// The player's list has [_putInFront] and its index [i] does not count it.
  bool _lags(int i, List<IndexedAudioSource> seq) =>
      i == _indexBefore && seq.any((s) => identical(s, _putInFront));

  /// Done when the platform has answered for it, however it went. A step inside
  /// the window waits for that: it goes by the index.
  Future<void>? _puttingInFront;

  /// The player's place in its window (see [_putInFront]).
  int? get _index => _indexOf(_audioPlayer);

  int? _indexOf(AudioPlayer p) {
    final i = p.currentIndex;
    if (i == null || _putInFront == null) return i;
    return _lags(i, p.sequence) ? i + 1 : i;
  }

  IndexedAudioSource? get _currentItem {
    final i = _index;
    final seq = _audioPlayer.sequence;
    return i == null || i < 0 || i >= seq.length ? null : seq[i];
  }

  static Uri? _uriOf(AudioSource? source) {
    if (source is ClippingAudioSource) return source.child.uri;
    if (source is UriAudioSource) return source.uri;
    // ignore: experimental_member_use
    if (source is LockCachingAudioSource) return source.uri;
    return null;
  }

  /// The song's own URL behind [source]: the byte proxy serves a localhost one.
  String? _upstreamOf(AudioSource? source) {
    final uri = _uriOf(source);
    if (uri == null) return null;
    return _proxy?.upstreamOf(uri) ?? uri.toString();
  }

  @visibleForTesting
  String? debugUpstreamOf(AudioSource source) => _upstreamOf(source);

  Future<SourceProbe> _probeCurrent() async {
    final source = _currentItem;
    if (_uriOf(source)?.scheme == 'file') return (isFile: true, status: null);
    final url = _upstreamOf(source);
    if (url == null) return (isFile: false, status: null);
    final status = await _probeUrl(Uri.parse(url), <String, String>{
      'User-Agent':
          InnerTubeService.userAgentForStreamUrl(url) ?? kWebRemixUserAgent,
    });
    return (isFile: false, status: status);
  }

  static Future<int> _probeStatus(Uri url, Map<String, String> headers) async {
    const limit = Duration(seconds: 5);
    final client = HttpClient()..connectionTimeout = limit;
    try {
      final request = await client.getUrl(url).timeout(limit);
      headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      return (await request.close().timeout(limit)).statusCode;
    } finally {
      client.close(force: true);
    }
  }

  /// Replaces the failed item with a freshly built one and loads the window
  /// again at [at]; the rest of the window stays as it is.
  Future<bool> _reloadCurrent(
    String songId, {
    required Duration Function() at,
    required bool dropCache,
    required bool Function() stillWanted,
  }) async {
    final fileFailed = _uriOf(_currentItem)?.scheme == 'file';
    if (dropCache) {
      // A finished cache file that cannot be played would be served for ever.
      // Only the cache: a download or the listener's own file is never removed.
      final cached = await cachedAudioFile(songId);
      if (cached != null && stillWanted()) {
        try {
          await File(cached).delete();
        } catch (_) {}
      }
    }
    final source = await freshSource?.call(songId, fileFailed: fileFailed);
    if (!stillWanted()) return false;
    if (source == null) throw StateError('no source for $songId');

    beforeTransport?.call();
    final clip = _nativeClip;
    _nativeClip = null; // the original goes back in with the rest
    final index = _index ?? -1;
    final sources = <AudioSource>[
      for (final s in _audioPlayer.sequence)
        clip != null && identical(s, clip.clipped) ? clip.original : s,
    ];
    if (index < 0 || index >= sources.length) return false;
    sources[index] = source;
    if (!_playWanted) await _audioPlayer.pause();
    if (!stillWanted()) return false;

    final position = at();
    await _audioPlayer.setAudioSources(sources,
        initialIndex: index, initialPosition: position);
    _heard = (songId, position);
    _pruneProxy();
    _publishQueue();
    if (stillWanted() && _playWanted) {
      unawaited(_requestPlay());
      _resumeWanted = false;
    }
    return true;
  }

  bool get _playWanted => _audioPlayer.playing || _resumeWanted;

  void _watchPlayback() {
    void ignore(Object _) {}
    _subscriptions.add(_positionRelay.stream.listen((_) {
      final state = _audioPlayer.processingState;
      if (state != ProcessingState.ready &&
          state != ProcessingState.buffering) {
        return;
      }
      final id = currentWindowId;
      if (id == null) return;
      final at = activePosition;
      _heard = (id, at);
      if (_audioPlayer.playing) _recovery.onProgress(id, at);
    }, onError: ignore));
    // just_audio pauses and resumes itself on audio focus changes.
    _subscriptions.add(_playingRelay.stream.listen((playing) {
      if (playing) {
        _recovery.onResume();
      } else {
        _recovery.onPaused();
      }
    }, onError: ignore));
  }

  /// The MediaItem id of whichever window entry the player is on, or null.
  ///
  /// This is the signal that the track changed. The player advances within its
  /// window by itself, so this — not a synthesised skip event — is what tells
  /// the rest of the app a new song started.
  final _windowIndexController = StreamController<String?>.broadcast();
  Stream<String?> get windowIndexStream => _windowIndexController.stream;

  void _emitWindowIndex() {
    _subscriptions.add(_indexRelay.stream.listen((index) {
      final seq = _audioPlayer.sequence;
      if (index == null || index < 0 || index >= seq.length) {
        _windowIndexController.add(null);
        return;
      }
      if (_putInFront case final front?) {
        if (_lags(index, seq)) {
          _publishQueue(); // before the place in it that goes with it
          return; // the same song as before
        }
        if (seq.any((s) => identical(s, front))) _putInFront = null;
      }
      final tag = seq[index].tag;
      _windowIndexController.add(tag is MediaItem ? tag.id : null);
    }));
  }

  /// Records how long the current track took to produce its first sample.
  ///
  /// Stops measuring once a non-zero position is seen for the current request,
  /// so a long track does not keep re-reporting the first second.
  void _measureStartLatency() {
    _subscriptions.add(_positionRelay.stream.listen((pos) {
      final requestedAt = _playRequestedAtMs;
      if (requestedAt == null || _startLatencyMs != null) return;
      if (pos <= Duration.zero) return;
      final ms = DateTime.now().millisecondsSinceEpoch - requestedAt;
      _startLatencyMs = ms;
      if (kDebugMode) {
        debugPrint('AUDIO_LATENCY start=${ms}ms buffered='
            '${_audioPlayer.bufferedPosition.inMilliseconds}ms '
            'window=${_windowTracks.length}');
      }
    }));
  }

  Future<void> _initAudioSession() {
    if (_isInitialized) return Future<void>.value();
    // Single-flight, not just a flag.
    //
    // Construction calls this unawaited and playback awaits it. With only the
    // `_isInitialized` guard both ran, because neither had set it yet: the
    // session was configured twice, the interruption/becoming-noisy listeners
    // were registered twice, and the second `configure` renegotiated audio focus
    // underneath a player that had already started - so the first tap after a
    // cold start went silent and only the second press worked. Sharing one
    // Future means the configuration happens once and every caller waits for
    // that same attempt.
    return _sessionInitFuture ??= _configureAudioSession().whenComplete(() {
      _sessionInitFuture = null;
    });
  }

  Future<void> _configureAudioSession() async {
    try {
      // AutoMix mode must be on before the first stream configuration (it is what holds offload
      // off, so ExoPlayer decodes to PCM the sink can see). Playback waits for this method.
      if (_nativeMix || kAutomixDump) {
        await applyAutomixDefines(NativeMixer.shared, nativeMix: _nativeMix, dump: kAutomixDump);
      }
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playback,
        avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.duckOthers,
        avAudioSessionMode: AVAudioSessionMode.defaultMode,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.music,
          usage: AndroidAudioUsage.media,
          flags: AndroidAudioFlags.none,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
        androidWillPauseWhenDucked: false, // Don't stop music on notifications
      ));

      // BATTERY FIX: Handle audio interruptions (calls, other apps, etc.)
      _subscriptions
          .add(session.interruptionEventStream.listen(onInterruption));

      // BATTERY FIX: Handle becoming noisy (headphones unplugged)
      _subscriptions.add(session.becomingNoisyEventStream
          .listen((_) => onBecomingNoisy()));

      _isInitialized = true;
    } catch (e) {
      debugPrint('Error initializing audio session: $e');
      // A failed configure must not latch: the next attempt gets to try again
      // rather than the session being permanently "initialised" but dead.
      _isInitialized = false;
    }
  }

  bool _wasPlayingBeforeInterruption = false;

  /// Audio focus taken and given back. A song still loading counts as playing
  /// when it was going to.
  @visibleForTesting
  void onInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      // Interruption started
      switch (event.type) {
        case AudioInterruptionType.duck:
          // Lower volume temporarily (handled by system)
          break;
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // Pause playback; remember whether WE were playing so we only
          // resume what was actually playing before the interruption.
          _wasPlayingBeforeInterruption =
              isLoading ? _comingWanted : _audioPlayer.playing;
          _pauseAllDecks();
          break;
      }
      return;
    }
    // Interruption ended - resume ONLY if it was playing before
    if (_wasPlayingBeforeInterruption) {
      if (isLoading) {
        _setLoadWish(true);
        onLoadWishChanged?.call();
      } else if (_recovery.holding) {
        unawaited(resume());
      } else if (_audioPlayer.processingState != ProcessingState.idle) {
        _audioPlayer.play();
      }
    }
    _wasPlayingBeforeInterruption = false;
  }

  /// Headphones unplugged (standard behavior: pause).
  @visibleForTesting
  void onBecomingNoisy() => _pauseAllDecks();

  Future<void> play(String? url, {
    bool isLocal = false,
    AudioSource? customSource,
    Map<String, String>? headers,
    String? title,
    String? artist,
    String? artUri,
    String? id,
    bool hasPrevious = false,
    bool hasNext = false,
  }) async {
    try {
      if (url == null && customSource == null) {
        throw Exception('Cannot play: Both URL and source are null');
      }

      await _initAudioSession();

      final source = customSource ??
          await buildSource(
            url: url,
            isLocal: isLocal,
            headers: headers,
            title: title,
            artist: artist,
            artUri: artUri,
            id: id,
          );
      if (source == null) {
        throw Exception('Cannot play: no playable source for $id');
      }

      await playSources([source], title: title, artist: artist, artUri: artUri, id: id);
    } on PlayerException catch (e) {
      // Rethrow as-is. Wrapping it in a bare Exception erased the type, so a
      // caller inspecting `code` could no longer classify the failure.
      if (kDebugMode) debugPrint('AudioService: PlayerException: ${e.message}');
      rethrow;
    } catch (e) {
      if (kDebugMode) debugPrint('AudioService: Error playing: $e');
      throw Exception('Failed to play audio: $e');
    }
  }

  /// The request headers for [url]: [headers] first, else the user agent of the client that signed
  /// it (googlevideo rejects a stream whose UA does not match).
  static Map<String, String> _upstreamHeaders(String url, Map<String, String>? headers) {
    final resolved = <String, String>{
      'Accept-Encoding': 'gzip',
      if (headers != null) ...headers,
    };
    if (!resolved.containsKey('User-Agent')) {
      if (url.contains('c=ANDROID')) {
        resolved['User-Agent'] =
            'com.google.android.youtube/17.31.35 (Linux; U; Android 11) gzip';
      } else if (url.contains('c=IOS')) {
        resolved['User-Agent'] =
            'com.google.ios.youtube/19.29.1 (iPhone; CPU iPhone OS 17_5_1 like Mac OS X)';
      }
    }
    return resolved;
  }

  /// Builds a tagged, cache-backed [AudioSource] for one resolved track.
  ///
  /// Every source produced here MUST carry a [MediaItem] tag. The background
  /// media session does an unchecked `source.tag as MediaItem` over the whole
  /// sequence (`just_audio_background`, `queue.add(sequence.map(...))`), so a
  /// single untagged entry throws and takes the notification down with it.
  /// Returns null rather than an untagged source when there is nothing to play.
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
    if (url == null || url.isEmpty) return null;

    // A warmed connection for this exact URL wins, and is consumed once.
    // (Not for a transition's incoming deck: that source must never write the
    // cache file another deck may be filling for the same song.)
    final preloaded = cacheWrites ? takePreloaded(url) : null;
    if (preloaded != null) {
      return _retag(preloaded,
          id: id, url: url, title: title, artist: artist, artUri: artUri);
    }

    final Uri uri;
    try {
      uri = isLocal ? Uri.file(url) : Uri.parse(url);
    } catch (e) {
      throw Exception('Invalid URL: $e');
    }

    // Explicit headers (e.g. the ANDROID_VR UA that StreamResolutionService
    // derives) take precedence; otherwise sniff legacy client params from the
    // URL. googlevideo rejects playback when the UA does not match the client
    // that signed the URL.
    final resolvedHeaders = _upstreamHeaders(url, headers);

    // Never null: the cast above is unchecked, so a missing title would
    // produce a null tag and break the media session.
    final tag = MediaItem(
      id: (id != null && id.isNotEmpty) ? id : url,
      title: title ?? 'Unknown Track',
      artist: artist ?? 'Unknown Artist',
      artUri: _artUri(artUri),
    );

    if (isLocal) {
      return AudioSource.file(url, tag: tag);
    }

    if (id != null && id.isNotEmpty) {
      try {
        final dir = await _getAudioCacheDir();
        final sanitizedId = id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
        final cacheFile = File('${dir.path}/audio_$sanitizedId.m4a');
        if (await cacheFile.exists() && (await cacheFile.length()) > 100000) {
          return AudioSource.file(cacheFile.path, tag: tag);
        }
        // The incoming deck of a transition plays straight from the network when
        // the song is not fully cached: a second LockCachingAudioSource on the
        // same cache file, in a second player, would have two writers.
        if (!cacheWrites) {
          return await _proxied(uri, resolvedHeaders, tag) ??
              AudioSource.uri(
                uri,
                headers: resolvedHeaders.isNotEmpty ? resolvedHeaders : null,
                tag: tag,
              );
        }
        unawaited(_pruneAudioCacheIfNeeded());
        final proxied =
            await _proxied(uri, resolvedHeaders, tag, cachePath: cacheFile.path);
        if (proxied != null) return proxied;
        return LockCachingAudioSource(
          uri,
          cacheFile: cacheFile,
          headers: resolvedHeaders.isNotEmpty ? resolvedHeaders : null,
          tag: tag,
        );
      } catch (_) {
        // Fall through to a plain URI source; still tagged.
      }
    }

    return await _proxied(uri, resolvedHeaders, tag) ??
        AudioSource.uri(
          uri,
          headers: resolvedHeaders.isNotEmpty ? resolvedHeaders : null,
          tag: tag,
        );
  }

  /// [uri] served by the byte proxy isolate: a plain localhost URL, with no
  /// headers, so just_audio has nothing to proxy itself and ExoPlayer reads from
  /// the isolate. Null when the proxy is off or could not start; the caller then
  /// builds the source just_audio's own way.
  Future<IndexedAudioSource?> _proxied(
    Uri uri,
    Map<String, String> headers,
    MediaItem tag, {
    String? cachePath,
  }) async {
    final local = await _proxy?.register(
      url: uri.toString(),
      headers: headers,
      cachePath: cachePath,
    );
    return local == null ? null : AudioSource.uri(local, tag: tag);
  }

  /// Rebuilds [source] carrying [tag], so a preloaded source (created before
  /// the track's metadata was known) still satisfies the media session's
  /// unchecked `tag as MediaItem` cast.
  Future<IndexedAudioSource> _retag(
    AudioSource source, {
    required String? id,
    required String url,
    String? title,
    String? artist,
    String? artUri,
  }) async {
    final tag = MediaItem(
      id: (id != null && id.isNotEmpty) ? id : url,
      title: title ?? 'Unknown Track',
      artist: artist ?? 'Unknown Artist',
      artUri: _artUri(artUri),
    );
    if (source is LockCachingAudioSource) {
      // cacheFile is a Future<File> on the getter but the constructor takes a
      // File, so the original cannot be reused as-is; resolve the path and
      // reopen the same file, which keeps the warmed bytes.
      final file = await source.cacheFile;
      return LockCachingAudioSource(
        source.uri,
        cacheFile: file,
        headers: source.headers,
        tag: tag,
      );
    }
    if (source is UriAudioSource) {
      return AudioSource.uri(source.uri, headers: source.headers, tag: tag);
    }
    return source as IndexedAudioSource;
  }

  /// Installs [sources] as the player's queue and starts playback.
  ///
  /// This is the single place the player queue is set. A window of real,
  /// already-resolved tracks means ExoPlayer transitions between them
  /// seamlessly, so the player — not the caller — performs the advance.
  /// Callers use [seekToNext] when the next track is already in the window,
  /// and come back here only when it is not.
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
    if (sources.isEmpty) {
      throw Exception('playSources: empty window');
    }
    await _initAudioSession();

    final epoch = ++_sourceEpoch;
    _recovery.cancel();
    _resumeWanted = false;
    _incomingOnStandby = false;

    // A new window ends any transition in flight: both decks, gains restored.
    beforeTransport?.call();
    _nativeClip = null; // whatever a native mix had put in the old window goes with it
    // Paused, not stopped: the player is kept for the new window. (Left playing,
    // it would start the new source before it may be heard.)
    if (_audioPlayer.playing) {
      await _audioPlayer.pause();
    }
    await _decks.standbyIfAny?.stop();
    _activeGain = 1.0;
    _standbyGain = 0.0;
    await _audioPlayer.setVolume(_userVolume);

    _windowTracks = List<String?>.filled(sources.length, null, growable: true);
    _putInFront = null;
    _puttingInFront = null;
    _markPlayRequested();

    if (kDebugMode) {
      debugPrint('AudioService: playSources window=${sources.length} '
          'index=$initialIndex pos=$initialPosition');
    }

    await _audioPlayer.setAudioSources(
      sources,
      initialIndex: initialIndex.clamp(0, sources.length - 1),
      initialPosition: initialPosition,
    );
    if (kDebugMode) debugPrint('AudioService: setAudioSources done');
    if (epoch == _sourceEpoch) {
      _loadedEpoch = epoch;
      final head = currentWindowId;
      if (head != null) _heard = (head, initialPosition);
    }
    // The previous window is gone: the proxy can stop serving it.
    _pruneProxy();
    // Speed/pitch survive a source swap only if reapplied; ExoPlayer resets
    // them on setAudioSources.
    if (_speed != 1.0) await _audioPlayer.setSpeed(_speed);
    if (_pitch != 1.0) await setPitch(_pitch);
    _publishQueue();
    // A link checked beside the load: nothing is heard from one that fails. The
    // load nearly always takes longer than the check; a check that is slower
    // than this does not hold the song back (the recovery answers a link that
    // turns out bad).
    if (confirm != null) {
      final passed = await confirm.timeout(_confirmPatience, onTimeout: () => true);
      if (epoch != _sourceEpoch) return;
      if (!passed) throw const LinkRefused();
    }
    // Stopped or replaced while it loaded: it must not start now.
    if (epoch != _sourceEpoch) return;
    // Paused while it loaded: it is here, at its start, and stays quiet.
    if (isLoading && !_comingWanted) return;
    // `play()` must not be awaited bare. Its future resolves when the player
    // reports playing, and that report can already have happened - or arrive
    // via a path the request is not listening on - while audio is genuinely
    // playing. Awaiting it then wedges the whole playback pipeline: the track
    // is audible but nothing after this line ever runs (no window fill, no
    // station, no state update), and every later tap piles another stuck call
    // on top. Real failures still surface through the playback error listener,
    // and a play that silently fails to activate the session is retried
    // inside [_requestPlay].
    unawaited(_requestPlay().then((_) {
      if (kDebugMode) debugPrint('AudioService: play() returned');
    }));
  }

  static const Duration _confirmPatience = Duration(milliseconds: 1500);

  /// Extends the live window without interrupting playback.
  Future<void> appendWindow(List<AudioSource> sources) async {
    if (sources.isEmpty) return;
    _windowTracks.addAll(List<String?>.filled(sources.length, null, growable: true));
    await _audioPlayer.addAudioSources(sources);
    _publishQueue();
    engineEvent?.call();
  }

  /// Inserts [source] at [index] in the live window without interrupting
  /// playback, used to put a preceding track in front of the head.
  ///
  /// The player's current item stays current — only its index moves — so this
  /// is safe to call mid-track. If the player rejects it the tracking list is
  /// rolled back, because a placeholder with no matching source would make
  /// [windowTrackIds] report a track that is not loaded.
  ///
  /// In line with the other edits that go by an index: one worked out before it
  /// and carried out after it would take out the song before the one meant.
  Future<void> insertWindowAt(int index, AudioSource source) {
    final tracks = _windowTracks;
    return _editClip(() async {
      // Another window has come meanwhile: the song belongs to the old one.
      if (identical(tracks, _windowTracks)) await _insertAt(index, source);
    });
  }

  Future<void> _insertAt(int index, AudioSource source) async {
    final tracks = _windowTracks;
    final at = index.clamp(0, tracks.length);
    tracks.insert(at, null);
    Completer<void>? answered;
    if (at <= (_index ?? -1)) {
      _indexBefore = _index!;
      _putInFront = source;
      _puttingInFront = (answered = Completer<void>()).future;
    }
    try {
      await _audioPlayer.insertAudioSource(at, source);
      _publishQueue();
    } catch (e) {
      // [_putInFront] stays: just_audio's list keeps the song all the same, and
      // the player has not moved.
      if (identical(tracks, _windowTracks)) tracks.removeAt(at);
      rethrow;
    } finally {
      if (identical(_puttingInFront, answered?.future)) _puttingInFront = null;
      answered?.complete();
    }
  }

  /// Identifiers of the tracks currently in the player window, index-aligned.
  ///
  /// Read from the player's own sequence so it can never drift from what is
  /// actually loaded. Used to decide whether a seek stays inside the window
  /// or needs a rebuild.
  List<String?> get windowTrackIds =>
      _audioPlayer.sequence.map((s) => s.tag is MediaItem ? (s.tag! as MediaItem).id : null).toList();

  /// The windowed track after the current one, or null if the window ends here.
  String? get nextWindowTrackId {
    final seq = _audioPlayer.sequence;
    final i = _index;
    if (i == null || i + 1 >= seq.length) return null;
    final tag = seq[i + 1].tag;
    return tag is MediaItem ? tag.id : null;
  }

  bool get hasNextInWindow =>
      _puttingInFront == null ? _audioPlayer.hasNext : nextWindowTrackId != null;
  bool get hasPreviousInWindow =>
      _puttingInFront == null ? _audioPlayer.hasPrevious : windowIndex > 0;

  /// Where the player is in its window, or -1 when nothing is loaded.
  ///
  /// Read to tell "the sequence ended" from "ExoPlayer is halfway through
  /// stepping to the next item", which look identical from the outside.
  int get windowIndex => _index ?? -1;

  Future<void> seekToNextInWindow() {
    final busy = _puttingInFront;
    if (busy != null) return busy.then((_) => seekToNextInWindow());
    beforeTransport?.call();
    _recovery.cancel();
    // A native mix has put a clipped copy of the next song in the window: it must not be what a
    // skip lands on (it would start mid-song).
    final restore = _clipInWindow ? restoreNextAfterNativeMix() : null;
    if (restore != null) return restore.then((_) => _audioPlayer.seekToNext());
    return _audioPlayer.seekToNext();
  }
  Future<void> seekToPreviousInWindow() {
    final busy = _puttingInFront;
    if (busy != null) return busy.then((_) => seekToPreviousInWindow());
    beforeTransport?.call();
    _recovery.cancel();
    final restore = _clipInWindow ? restoreNextAfterNativeMix() : null;
    if (restore != null) return restore.then((_) => _audioPlayer.seekToPrevious());
    // "Previous" restarts the song when it is past the first few seconds; a song that a native
    // mix resumed restarts from its real start, not from where the clip begins.
    if (_nativeMix &&
        _clipOffsetOf(_audioPlayer) > Duration.zero &&
        activePosition > const Duration(seconds: 3)) {
      return seekTo(Duration.zero);
    }
    return _audioPlayer.seekToPrevious();
  }
  /// Applies the app's repeat mode to the player.
  ///
  /// Repeat-one is delegated so it becomes a gapless native loop rather than
  /// the full re-resolve it used to be. Repeat-all is deliberately NOT
  /// delegated: the window is a bounded few tracks, so `LoopMode.all` there
  /// would loop the window rather than the playlist, and the provider drives
  /// repeat-all explicitly.
  Future<void> applyRepeatMode({required bool repeatOne}) async {
    await _audioPlayer.setLoopMode(repeatOne ? LoopMode.one : LoopMode.off);
  }

  @override
  Future<void> seekTo(Duration position) async {
    beforeTransport?.call();
    if (_recovery.onSeek(position)) return; // it resumes there
    try {
      if (_nativeMix) {
        if (_clipInWindow) await restoreNextAfterNativeMix();
        // A song resumed by a native mix is a clip: its clock starts where the clip does.
        final offset = _clipOffsetOf(_audioPlayer);
        if (offset > Duration.zero) {
          if (position < offset) {
            await _unclipCurrentAndSeek(position);
            return;
          }
          position -= offset;
        }
      }
      await _audioPlayer.seek(position);
    } catch (e) {
      debugPrint('Error seeking audio: $e');
      throw Exception('Failed to seek audio: $e');
    }
  }

  Future<void> playLocalFile(String filePath, {
    String? title,
    String? artist,
    String? artUri,
    String? id,
    bool hasPrevious = false,
    bool hasNext = false,
  }) async {
    await play(filePath, isLocal: true, title: title, artist: artist, artUri: artUri, id: id, hasPrevious: hasPrevious, hasNext: hasNext);
  }

  /// Silences what is sounding, at once, and keeps the player for the song that
  /// comes next. [stop] gives the player up, and the next song then waits for a
  /// new one to be built.
  Future<void> silence() async {
    _playRequestSeq++;
    try {
      _sourceEpoch++;
      _resumeWanted = false;
      _incomingOnStandby = false;
      _recovery.cancel();
      beforeTransport?.call();
      await _audioPlayer.pause();
      await _decks.standbyIfAny?.pause();
      if (_clipInWindow) await restoreNextAfterNativeMix();
      _activeGain = 1.0;
      _standbyGain = 0.0;
    } catch (e) {
      debugPrint('Error silencing audio: $e');
      throw Exception('Failed to silence audio: $e');
    }
  }

  Future<void> pause() async {
    // Retires any in-flight [_requestPlay] retry loop before pausing.
    //
    // That loop's only cancellation is [_playRequestSeq], and until now only a
    // newer *play* request bumped it - so a pause did not stop it. The loop
    // wakes up after the pause, checks `playing`, finds false (which the pause
    // is exactly why it finds), and re-issues play. The song pauses for about a
    // second and then carries on, and only the press that happens to land after
    // the loop exhausts its attempts sticks - which is why it took two or three
    // taps to pause.
    _playRequestSeq++;
    _resumeWanted = false;
    _setLoadWish(false);
    _recovery.onPaused();
    try {
      await _audioPlayer.pause();
      final standby = _decks.standbyIfAny;
      if (standby != null && standby.playing) await standby.pause();
    } catch (e) {
      debugPrint('Error pausing audio: $e');
      throw Exception('Failed to pause audio: $e');
    }
  }

  /// Asks the player to start, and insists that it actually did.
  ///
  /// `just_audio`'s [AudioPlayer.play] broadcasts `playing: true`
  /// optimistically and then *reverts* to false when
  /// `audioSession.setActive(true)` fails (just_audio.dart L1117-1120). It does
  /// not retry and it does not raise: there is no error for a listener to see.
  /// The session is routinely not ready yet immediately after a cold start or
  /// a resume, so the optimistic play evaporated and the app sat there paused
  /// with nothing wrong on screen - the only cure being a tap on play.
  ///
  /// So: issue the play, then check whether it took, and re-issue while it did
  /// not. [_playRequestSeq] makes a newer request invalidate an older retry loop
  /// so a fast tap-through cannot leave two loops fighting.
  Future<void> _requestPlay({int attempts = 3}) async {
    final seq = ++_playRequestSeq;
    for (var attempt = 0; attempt < attempts; attempt++) {
      // Checked *before* issuing play, not only after. The post-play check alone
      // still lets one spurious play() through: a pause landing during the
      // backoff delay bumps the sequence, but the loop had already decided to
      // play before it woke up, so it would resume a track the user had just
      // paused and only notice afterwards.
      if (seq != _playRequestSeq) return;
      if (_audioPlayer.playing) return;
      try {
        // play() completes on the platform play request, which can hang if the
        // session never activates. The timeout keeps the caller moving.
        await _audioPlayer.play().timeout(const Duration(seconds: 4));
      } catch (_) {
        // Fall through to the retry below.
      }
      if (seq != _playRequestSeq) return;
      if (_audioPlayer.playing) return;
      if (attempt == attempts - 1) break;
      if (kDebugMode) {
        debugPrint('AudioService: play() did not take '
            '(attempt ${attempt + 1}/$attempts) - session not active, retrying');
      }
      await Future<void>.delayed(Duration(milliseconds: 150 * (attempt + 1)));
    }
    if (kDebugMode && !_audioPlayer.playing) {
      debugPrint('AudioService: gave up asking the player to start');
    }
  }

  int _playRequestSeq = 0;

  /// Steps the cursor onto the entry after a dry-window repair.
  ///
  /// Deliberately not "call play() and hope the finished sequence continues":
  /// a completed player will not continue by itself, and resuming a completed
  /// item restarts *that item* from zero - the "the song played twice" report.
  /// Moving the cursor is the only unambiguous way to mean "carry on".
  Future<bool> advanceIntoWindow() async {
    if (!_audioPlayer.hasNext) return false;
    _recovery.cancel();
    if (_clipInWindow) await restoreNextAfterNativeMix();
    await _audioPlayer.seekToNext();
    await _requestPlay();
    return true;
  }

  Future<void> resume() async {
    // A song on its way starts when it arrives.
    if (isLoading) {
      _setLoadWish(true);
      return;
    }
    // A held song is loaded again before it is played.
    _resumeWanted = true;
    _recovery.onResume();
    if (_recovery.holding) {
      _publishSession();
      return;
    }
    _resumeWanted = false;
    // If the player has completed, the stream was likely closed. There is
    // nothing to resume *into* unless the window still holds a successor.
    if (_audioPlayer.processingState == ProcessingState.completed) {
      if (await advanceIntoWindow()) return;
      // Genuinely the end of everything: the only thing left to do is replay
      // the current item from the top, which is what a play press means here.
      await _audioPlayer.seek(Duration.zero);
    }
    await _requestPlay();
  }

  Future<void> stop() async {
    // Same hole as pause(), one layer out: a retry loop that wakes after a stop
    // would restart playback into a source that is being torn down.
    _playRequestSeq++;
    try {
      _sourceEpoch++;
      _resumeWanted = false;
      _incomingOnStandby = false;
      _recovery.cancel();
      beforeTransport?.call();
      if (_clipInWindow) await restoreNextAfterNativeMix();
      await _audioPlayer.stop();
      await _decks.standbyIfAny?.stop();
      _activeGain = 1.0;
      _standbyGain = 0.0;
      _preloadedUrl = null;
      _preloadedSource = null;
    } catch (e) {
      debugPrint('Error stopping audio: $e');
      throw Exception('Failed to stop audio: $e');
    }
  }

  bool _skipSilence = false;

  /// Skips silent passages inside a song, on every deck.
  Future<void> setSkipSilence(bool enabled) async {
    _skipSilence = enabled;
    try {
      await _audioPlayer.setSkipSilenceEnabled(enabled);
      final standby = _decks.standbyIfAny;
      if (standby != null) await standby.setSkipSilenceEnabled(enabled);
    } catch (e) {
      if (kDebugMode) debugPrint('AudioService: skip silence unavailable: $e');
    }
  }

  Future<void> setVolume(double volume) async {
    _userVolume = volume.clamp(0.0, 1.0);
    await _applyGains();
  }

  double _activeGain = 1.0;
  double _standbyGain = 0.0;

  /// The deck volumes: what the listener set, times each deck's fade gain.
  /// The only writer of deck volume, so a fade and the volume control can
  /// never fight over it.
  Future<void> _applyGains() {
    // Single flight, latest wins. The engine asks every 30 ms; if the platform
    // is slow to answer, a queue of stale volumes would play out in order and
    // the fade would run late. Instead a call made while one is in flight just
    // marks the gains dirty, and the flight goes round again with the newest.
    // Callers that await still get "volumes reflect what I asked for" when it
    // completes. Both decks are set together, not one after the other.
    final inFlight = _gainsFlight;
    if (inFlight != null) {
      _gainsDirty = true;
      return inFlight;
    }
    return _gainsFlight = _drainGains();
  }

  Future<void>? _gainsFlight;
  bool _gainsDirty = false;

  Future<void> _drainGains() async {
    try {
      do {
        _gainsDirty = false;
        final standby = _decks.standbyIfAny;
        await Future.wait<void>(<Future<void>>[
          _audioPlayer.setVolume(_userVolume * _activeGain),
          if (standby != null) standby.setVolume(_userVolume * _standbyGain),
        ]);
      } while (_gainsDirty);
    } finally {
      _gainsFlight = null;
    }
  }

  void _pauseAllDecks() {
    _resumeWanted = false;
    if (isLoading && _comingWanted) {
      _setLoadWish(false);
      onLoadWishChanged?.call();
    }
    _recovery.onPaused();
    _audioPlayer.pause();
    _decks.standbyIfAny?.pause();
  }

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await _audioPlayer.setSpeed(speed);
  }

  double _speed = 1.0;
  double get speed => _speed;

  Future<void> setPitch(double pitch) async {
    _pitch = pitch;
    try {
      await _audioPlayer.setPitch(pitch);
    } catch (e) {
      // setPitch unsupported off Android (just_audio logs internally).
      debugPrint('AudioService: setPitch unavailable: $e');
    }
  }

  double _pitch = 1.0;
  double get pitch => _pitch;

  // --- Preloading ---
  LockCachingAudioSource? _preloadedSource;
  String? _preloadedUrl;

  Future<void> preloadTrack(String url, {String? userAgent}) async {
    if (url == _preloadedUrl && _preloadedSource != null) return;
    if (kDebugMode) debugPrint("AudioService: Preloading track $url");
    _preloadedUrl = url;
    try {
      // Same UA discipline as buildSource(): if the caller doesn't specify one,
      // derive it from the URL — never default to a generic Chrome UA.
      final headers = <String, String>{
        'User-Agent': userAgent ?? InnerTubeService.userAgentForStreamUrl(url) ?? kWebRemixUserAgent,
        'Accept': '*/*',
        'Accept-Language': 'en-US,en;q=0.9',
        'Accept-Encoding': 'gzip',
        'Connection': 'keep-alive',
      };

      if (url.contains('googlevideo.com') || url.contains('youtube.com')) {
        headers['Referer'] = 'https://www.youtube.com/';
        headers['Origin'] = 'https://www.youtube.com';
      }
      _preloadedSource = LockCachingAudioSource(Uri.parse(url), headers: headers);
      if (kDebugMode) debugPrint("AudioService: Set up LockCachingAudioSource for $url");

    } catch (e) {
      if (kDebugMode) debugPrint("AudioService: Error preloading track $url: $e");
      _preloadedUrl = null;
      _preloadedSource = null;
    }
  }

  /// The preloaded source for [url], consumed once, or null.
  ///
  /// Kept so the existing prefetch path still short-circuits the first track
  /// of a window onto a connection that was already warmed.
  AudioSource? takePreloaded(String? url) {
    if (url == null || url != _preloadedUrl || _preloadedSource == null) {
      return null;
    }
    final s = _preloadedSource;
    _preloadedSource = null;
    _preloadedUrl = null;
    return s;
  }
  
  // Internal monitor for navigation
  //
  // RETIRED. The player now sequences real tracks itself, so there is no dummy
  // item left whose index change could be mistaken for "the user hit next".
  // The setup guard that used to live here existed only to hide those
  // self-inflicted index events; with the machine gone it has nothing to hide.

  /// Bumped every time a new source is installed (or playback is stopped).
  ///
  /// Long-running async work captures it and compares on resume; if it moved,
  /// the work belonged to a track the user has since left and must not touch
  /// player state. See [PlaybackRecovery].
  int _sourceEpoch = 0;

  // ── Session: what the lock screen, notification and headset see ───────────
  //
  // just_audio_background used to mirror the (single) player into the media
  // session. With two decks that cannot work - it supports one player - so the
  // mirror is ours, and it follows whichever deck is the session deck.

  void _bindSession() {
    void ignore(Object _) {}
    _subscriptions.add(
        _eventRelay.stream.listen((_) => _publishSession(), onError: ignore));
    _subscriptions.add(
        _stateRelay.stream.listen((_) => _publishSession(), onError: ignore));
    _subscriptions.add(_indexRelay.stream.listen((_) {
      _publishMedia();
      _publishSession();
      engineEvent?.call();
    }, onError: ignore));
    _subscriptions.add(
        _playingRelay.stream.listen((_) => engineEvent?.call(), onError: ignore));
    _subscriptions.add(
        _durationRelay.stream.listen((_) => _publishMedia(), onError: ignore));
  }

  void _publishSession() {
    final handler = MineAudioHandler.shared;
    if (handler == null) return;
    final p = _audioPlayer;
    final coming = _coming;
    if (coming != null) {
      handler.publishMedia(coming);
      handler.publish(
        playing: _comingWanted,
        processing:
            _comingFailed ? ProcessingState.ready : ProcessingState.loading,
        position: Duration.zero,
        buffered: Duration.zero,
        speed: _speed,
        queueIndex: null,
      );
      return;
    }
    // A held song is buffering, not idle: idle ends the foreground service,
    // and with it the wait for the network.
    final held = _recovery.heldPosition;
    final playing = p.playing || (held != null && _resumeWanted);
    handler.publish(
      playing: playing,
      processing: held == null
          ? p.processingState
          : (playing ? ProcessingState.buffering : ProcessingState.ready),
      position: held ?? (_nativeMix ? p.position + _clipOffsetOf(p) : p.position),
      buffered: _nativeMix ? p.bufferedPosition + _clipOffsetOf(p) : p.bufferedPosition,      speed: p.speed,
      queueIndex: _index,
    );
  }

  void _publishMedia() {
    final handler = MineAudioHandler.shared;
    if (handler == null || _coming != null) return;
    final p = _audioPlayer;
    final i = _index;
    final seq = p.sequence;
    if (i == null || i < 0 || i >= seq.length) {
      handler.publishMedia(null);
      return;
    }
    final tag = seq[i].tag;
    final duration = _nativeMix && p.duration != null ? p.duration! + _clipOffsetOf(p) : p.duration;
    handler.publishMedia(tag is MediaItem ? tag.copyWith(duration: duration) : null);
  }

  void _publishQueue() {
    final handler = MineAudioHandler.shared;
    if (handler == null) return;
    handler.publishQueue([
      for (final s in _audioPlayer.sequence)
        if (s.tag is MediaItem) s.tag as MediaItem,
    ]);
  }

  // ── Decks: the surface the TransitionEngine drives ────────────────────────
  //
  // Everything a crossfade needs and nothing else. The standby deck carries the
  // INCOMING track only (see decks.dart); the engine decides when and how.

  /// Called BEFORE anything the listener does to what is playing (a seek, a
  /// skip, a new window, a stop), so a transition in flight is abandoned with a
  /// short ramp rather than finished against nothing.
  VoidCallback? beforeTransport;

  /// Something the engine plans around changed: play/pause, the track, the
  /// window. The engine sleeps between songs and wakes on this.
  VoidCallback? engineEvent;

  Duration? get activeDuration {
    final d = _audioPlayer.duration;
    return !_nativeMix || d == null ? d : d + _clipOffsetOf(_audioPlayer);
  }

  Duration get activePosition => _nativeMix
      ? _audioPlayer.position + _clipOffsetOf(_audioPlayer)
      : _audioPlayer.position;

  /// The playing deck's Android audio session id (the native mixer's sink registers under it).
  int? get audioSessionId => _audioPlayer.androidAudioSessionId;

  bool get activePlaying => _audioPlayer.playing;

  /// The tag id of the session deck's current item, or null.
  String? get currentWindowId {
    final i = _index;
    final seq = _audioPlayer.sequence;
    if (i == null || i < 0 || i >= seq.length) return null;
    final tag = seq[i].tag;
    return tag is MediaItem ? tag.id : null;
  }

  Duration get standbyPosition => _decks.standbyIfAny?.position ?? Duration.zero;
  bool get standbyPlaying => _decks.standbyIfAny?.playing ?? false;
  ProcessingState get standbyProcessing =>
      _decks.standbyIfAny?.processingState ?? ProcessingState.idle;

  /// Loads [source] on the standby deck, silent and paused, cued at [cue].
  ///
  /// [rate] is a tempo stretch for beat matching, applied on top of the
  /// listener's own speed. The cue is reached by STARTING there rather than by
  /// seeking, so there is no discontinuity to hide.
  Future<void> prepareStandby(
    IndexedAudioSource source, {
    Duration cue = Duration.zero,
    double rate = 1.0,
  }) async {
    await _initAudioSession();
    final deck = _decks.standby;
    try {
      await deck.stop();
    } catch (_) {}
    _standbyGain = 0.0;
    await deck.setVolume(0.0);
    _incomingOnStandby = true;
    await deck.setAudioSources([source], initialIndex: 0, initialPosition: cue);
    final speed = _speed * rate;
    if ((deck.speed - speed).abs() > 1e-4) await deck.setSpeed(speed);
    if (_pitch != 1.0) {
      try {
        await deck.setPitch(_pitch);
      } catch (_) {}
    }
    if (_skipSilence) {
      try {
        await deck.setSkipSilenceEnabled(true);
      } catch (_) {}
    }
    // Same sequencing mode as the session deck, so the one-item window the
    // handoff leaves behind extends the way the old one did.
    final loop = _audioPlayer.loopMode;
    if (deck.loopMode != loop) await deck.setLoopMode(loop);
  }

  /// Starts the (already prepared, silent) standby deck.
  void playStandby() {
    _decks.standbyIfAny?.play().catchError((Object _) {});
  }

  /// Sets the two fade gains. 1.0 / 0.0 is "not mixing".
  void setDeckGains({required double active, required double standby}) {
    _activeGain = active.clamp(0.0, 1.0);
    _standbyGain = standby.clamp(0.0, 1.0);
    _applyGains().catchError((Object _) {});
  }

  /// Keeps the standby deck agreeing with the session deck about playing vs
  /// paused during a mix, so a pause (focus loss, the sleep timer, the button)
  /// takes both with it. The session deck is the one the listener controls:
  /// before the handoff it is the outgoing song, after it the incoming one, and
  /// the OTHER deck follows it either way.
  void mirrorDecks() {
    final standby = _decks.standbyIfAny;
    if (standby == null) return;
    final active = _audioPlayer;
    if (active.playing != standby.playing) {
      (active.playing ? standby.play() : standby.pause())
          .catchError((Object _) {});
    }
  }

  /// Makes the standby deck the session deck.
  ///
  /// A role swap, not a seek: nothing is re-buffered and no audio is rendered
  /// twice. The relays move to the new deck, so the rest of the app sees one
  /// continuous player whose item has changed - which is exactly what an
  /// ordinary gapless advance looks like to it.
  Future<void> swapDecks() async {
    final incoming = _decks.standbyIfAny;
    if (incoming == null) return;

    // A recovery of the song that just ended must not touch the new deck.
    _sourceEpoch++;
    _recovery.cancel();
    _incomingOnStandby = false;

    _decks.swap();
    _loadedEpoch = _sourceEpoch;
    final g = _activeGain;
    _activeGain = _standbyGain;
    _standbyGain = g;

    _windowTracks = <String?>[null];
    // Sequencing modes follow the listener, not the deck.
    final old = _decks.standbyIfAny;
    if (old != null && _audioPlayer.shuffleModeEnabled != old.shuffleModeEnabled) {
      await _audioPlayer.setShuffleModeEnabled(old.shuffleModeEnabled);
    }
    _attachFeeds(_decks.active);
    _publishMedia();
    _publishQueue();
    _publishSession();
    _pruneProxy();
  }

  /// Tells the byte proxy which of its streams a deck still holds, so it can
  /// drop the rest. The newest few are kept regardless: a source is registered
  /// a moment before a deck holds it.
  void _pruneProxy() {
    _proxy?.prune(inUse: [
      for (final deck in <AudioPlayer?>[_decks.active, _decks.standbyIfAny])
        if (deck != null)
          for (final source in deck.sequence)
            if (source is UriAudioSource) source.uri,
    ]);
  }

  /// Ends the standby deck's part: silence it, release its decoder, and give
  /// the next transition a clean deck.
  Future<void> retireStandby() async {
    final deck = _decks.standbyIfAny;
    if (deck == null) return;
    _incomingOnStandby = false;
    _standbyGain = 0.0;
    try {
      await deck.setVolume(0.0);
      await deck.stop();
    } catch (_) {}
    await _applyGains();
  }

  /// Puts the session deck back to plain playback after a mix: full gain, and
  /// the listener's own speed (a beat-matched stretch is walked back).
  Future<void> settleActive({bool resetSpeed = true}) async {
    _activeGain = 1.0;
    await _applyGains();
    if (resetSpeed && (_audioPlayer.speed - _speed).abs() > 1e-4) {
      await _audioPlayer.setSpeed(_speed);
    }
  }

  /// Sets the session deck's speed relative to the listener's own (1.0 = theirs).
  Future<void> setActiveRate(double rate) async {
    final target = _speed * rate;
    if ((_audioPlayer.speed - target).abs() > 1e-4) {
      await _audioPlayer.setSpeed(target);
    }
  }

  /// The same for the standby deck (the incoming song before the handoff).
  Future<void> setStandbyRate(double rate) async {
    final deck = _decks.standbyIfAny;
    if (deck == null) return;
    final target = _speed * rate;
    if ((deck.speed - target).abs() > 1e-4) {
      await deck.setSpeed(target);
    }
  }

  // -- Native mix (AutoMix v2, AUTOMIX_NATIVE) ------------------------------------------------------
  //
  // One player. For a mix the native renderer takes over inside the sink while the outgoing song
  // plays, and the song that follows in the window continues exactly where the renderer left it:
  // that item is a ClippingAudioSource(B, start: resumeMs). Everything here is inert unless the
  // flag is on.

  /// The window's next item as the app built it, and the clipped copy standing in for it.
  _NativeClip? _nativeClip;

  /// Clipping and restoring the next item take two edits of the window each. They run one after
  /// the other: a mix armed again while its predecessor was still being taken back found the window
  /// half edited and was refused.
  Future<void> _clipEdits = Future<void>.value();
  int _clipEditsOpen = 0;

  Future<T> _editClip<T>(Future<T> Function() edit) {
    _clipEditsOpen++;
    final run = _clipEdits.then((_) => edit()).whenComplete(() => _clipEditsOpen--);
    _clipEdits = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// A clipped next item is in the window, or on its way in or out of it. A skip or a seek takes
  /// it back FIRST (and so waits for the edits under way): one that ran in between landed on the
  /// copy, the copy was then removed, and the player fell through to the song after it.
  bool get _clipInWindow => _nativeClip != null || _clipEditsOpen > 0;

  /// Puts [by] where [old] stands in the window. IN FIRST, OUT SECOND: the other way round the
  /// window has no next item (or the one after it) for an instant, and the transition engine, which
  /// looks at the window on every change, takes that for a queue edit and abandons the mix it has
  /// just armed. Both items carry the same tag, so to everyone else nothing changes.
  Future<void> _swapInWindow(
    AudioPlayer p,
    IndexedAudioSource old,
    IndexedAudioSource by, {
    void Function()? onInserted,
  }) async {
    final at = p.sequence.indexWhere((s) => identical(s, old));
    if (at < 0) return;
    await p.insertAudioSource(at, by);
    onInserted?.call();
    // Looked up again: the window may have been edited meanwhile.
    final gone = p.sequence.indexWhere((s) => identical(s, old));
    if (gone >= 0 && gone != _indexOf(p)) await p.removeAudioSourceAt(gone);
  }

  /// How far into its song the player's current item starts. Only an item a native mix clipped
  /// has an offset (nothing else in the app is a ClippingAudioSource), so the listener's clock
  /// (position, duration, seeks) is the song's, not the clip's.
  /// The current item's length as the player has it now, null while unknown.
  Duration? get currentDuration {
    final d = _audioPlayer.duration;
    return d == null ? null : d + _clipOffsetOf(_audioPlayer);
  }

  Duration _clipOffsetOf(AudioPlayer p) =>
      _nativeMix ? clipOffsetOfSequence(p.sequence, _indexOf(p)) : Duration.zero;

  /// Replaces the item after the current one (which must be [nextId]) with [file] clipped to
  /// start at [start]. [useLazyPreparation] keeps the new item unprepared until it is needed.
  /// False when the window is not as expected; nothing is changed then.
  Future<bool> clipNextForNativeMix({
    required String nextId,
    required String file,
    required Duration start,
    bool streamed = false,
  }) =>
      _editClip(() => _clipNext(nextId: nextId, file: file, start: start, streamed: streamed));

  Future<bool> _clipNext({
    required String nextId,
    required String file,
    required Duration start,
    required bool streamed,
  }) async {
    if (!_nativeMix) return false;
    if (_nativeClip != null) await _restoreNext();
    final p = _audioPlayer;
    final i = _indexOf(p);
    final seq = p.sequence;
    if (i == null || i < 0 || i + 1 >= seq.length) return false;
    final original = seq[i + 1];
    final tag = original.tag;
    if (tag is! MediaItem || tag.id != nextId) return false;
    // A mix rendered from a HEAD file (the first bytes of the song, not the song) continues from the
    // item's own stream: the proxy serves what is not downloaded yet with a range request of its own.
    // The clip's child is then the original's own URI, never the head file (it would end mid-song).
    final Uri? streamUri = streamed && original is UriAudioSource ? original.uri : null;
    if (streamed && streamUri == null) return false;
    final clipped = ClippingAudioSource(
      child: streamUri != null ? AudioSource.uri(streamUri) : AudioSource.file(file),
      start: start,
      tag: tag,
    );
    // Recorded before the awaits: a skip during them must find it and put the original back.
    final record = _NativeClip(original, clipped);
    _nativeClip = record;
    try {
      await _swapInWindow(p, original, clipped, onInserted: () => record.inserted = true);
      return record.inserted;
    } catch (e) {
      if (kDebugMode) debugPrint('AudioService: clipNext failed: $e');
      await _restoreNext();
      return false;
    }
  }

  /// Puts the original next item back in place of the clipped copy. A no-op when nothing was
  /// clipped, or when the clipped item is the one playing (then it is the song, and stays).
  Future<void> restoreNextAfterNativeMix() => _editClip(_restoreNext);

  /// Takes everything after the song [id] (after the current item when it is not
  /// there) out of the window, so the player ends there by itself. In line with
  /// the clip edits: a native mix's copy of the next song goes with the rest.
  Future<void> dropWindowAfter(String id) => _editClip(() async {
        final p = _audioPlayer;
        final current = _indexOf(p);
        if (current == null) return;
        // Not before [current]: a mix may have moved the screen on while the
        // player is still on the song before.
        var keep = p.sequence.indexWhere(
            (s) => s.tag is MediaItem && (s.tag! as MediaItem).id == id, current);
        if (keep < 0) keep = current;
        final end = p.sequence.length;
        if (keep + 1 >= end) return;
        final clipped = _nativeClip?.clipped;
        if (clipped != null &&
            p.sequence.skip(keep + 1).any((s) => identical(s, clipped))) {
          _nativeClip = null;
        }
        await p.removeAudioSourceRange(keep + 1, end);
        if (_windowTracks.length > keep + 1) {
          _windowTracks.removeRange(keep + 1, _windowTracks.length);
        }
        _publishQueue();
        engineEvent?.call();
      });

  Future<void> _restoreNext() async {
    final clip = _nativeClip;
    _nativeClip = null;
    if (clip == null) return;
    final p = _audioPlayer;
    final seq = p.sequence;
    final cur = _indexOf(p);
    final at = seq.indexWhere((s) => identical(s, clip.clipped));
    if (at < 0) {
      // Someone else changed the window (a queue edit): leave it as they made it. Unless the
      // clip never got in: clipNextForNativeMix failed between the removal and the insertion, and
      // the next item is missing.
      if (clip.inserted || cur == null || cur + 1 > seq.length) return;
      final next = cur + 1 < seq.length ? seq[cur + 1].tag : null;
      final originalTag = clip.original.tag;
      final present = next is MediaItem && originalTag is MediaItem && next.id == originalTag.id;
      if (present) return;
      try {
        await p.insertAudioSource(cur + 1, clip.original);
      } catch (_) {}
      return;
    }
    if (cur == null || at != cur + 1) return;
    try {
      if (seq.any((s) => identical(s, clip.original))) {
        // The original never left (the swap failed halfway): only the copy goes.
        await p.removeAudioSourceAt(at);
      } else {
        await _swapInWindow(p, clip.clipped, clip.original);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('AudioService: restoreNext failed: $e');
    }
  }

  /// A seek to before the point where the current (clipped) item starts: the song's real start
  /// is in the file the clip was cut from, so play that from [position] instead.
  Future<void> _unclipCurrentAndSeek(Duration position) async {
    final p = _audioPlayer;
    final i = _indexOf(p);
    final seq = p.sequence;
    if (i == null || i < 0 || i >= seq.length || seq[i] is! ClippingAudioSource) {
      await p.seek(position);
      return;
    }
    final clip = seq[i] as ClippingAudioSource;
    final full = AudioSource.uri(clip.child.uri, tag: clip.tag);
    _windowTracks.insert(i.clamp(0, _windowTracks.length), null);
    await p.insertAudioSource(i, full);
    await p.seek(position, index: i);
    final stale = (i + 1).clamp(0, _windowTracks.length - 1);
    if (stale < _windowTracks.length) _windowTracks.removeAt(stale);
    await p.removeAudioSourceAt(i + 1);
  }
  void dispose() {
    _recovery.cancel();
    // FIX: Cancel all subscriptions before disposing
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    
    unawaited(_proxy?.dispose().catchError((Object e) {
      if (kDebugMode) debugPrint('AudioService: proxy dispose failed: $e');
    }));
    _decks.dispose();
    for (final relay in <DeckRelay<dynamic>>[
      _positionRelay,
      _durationRelay,
      _playingRelay,
      _stateRelay,
      _processingRelay,
      _volumeRelay,
      _indexRelay,
      _eventRelay,
    ]) {
      relay.dispose();
    }
    _onSkipToNextController.close();
    _onSkipToPreviousController.close();
  }
}

/// [PlaybackRecovery]'s view of the decks.
class _RecoveryAdapter implements RecoveryHost {
  _RecoveryAdapter(this._audio);

  final AudioService _audio;

  @override
  int get epoch => _audio._sourceEpoch;
  @override
  String? get songId => _audio.currentWindowId;
  @override
  Duration get position {
    final heard = _audio._heard;
    return heard != null && heard.$1 == songId
        ? heard.$2
        : _audio.activePosition;
  }

  @override
  bool get playWanted => _audio._playWanted;
  @override
  bool get connected => _audio._isConnected();
  @override
  Stream<bool> get connectivity => _audio._connectivity;
  @override
  Future<SourceProbe> probe() => _audio._probeCurrent();

  @override
  Future<bool> reload(String songId,
          {required Duration Function() at,
          required bool dropCache,
          required bool Function() stillWanted}) =>
      _audio._reloadCurrent(songId,
          at: at, dropCache: dropCache, stillWanted: stillWanted);

  @override
  Future<void> seek(Duration to) => _audio.seekTo(to);

  @override
  void pause() {
    _audio._resumeWanted = false;
    unawaited(_audio._audioPlayer.pause().catchError((Object _) {}));
  }

  @override
  void stateChanged() => _audio._publishSession();

  @override
  void stopped(String songId, RecoveryStop why) =>
      _audio.onRecoveryStopped?.call(songId, why);
}

/// How a prefetch of a window song's cache file ended: the file (null unless it is whole) and why.
@immutable
class AudioPrefetch {
  const AudioPrefetch(this.file, this.why);

  final String? file;

  /// `cached` (it was already whole), `done` (downloaded now), or why not: `unregistered` (the
  /// proxy has nothing under that cache path), `failed` (the download did not finish),
  /// `timeout` (it was still arriving when the time given ran out), `no_proxy`.
  final String why;
}

/// How [AudioService.prefetchHeadDetailed] ended: the file with the song's first bytes (or the whole
/// song's cache file), why, and what the fetch did (null when nothing was fetched).
@immutable
class AudioHeadPrefetch {
  const AudioHeadPrefetch(this.file, this.why, this.fetch);

  final String? file;
  final String why;
  final HeadFetch? fetch;
}

/// What a native mix swapped in the player's window: the item as the app built it, and the clipped
/// copy that stands in for it until the mix has played.
class _NativeClip {
  _NativeClip(this.original, this.clipped);

  final IndexedAudioSource original;
  final ClippingAudioSource clipped;

  /// The clipped copy is in the window (false while it is being swapped in).
  bool inserted = false;
}

/// Where the item at [index] of [sequence] starts in its song: the clip start of a
/// ClippingAudioSource (only a native mix makes one), else zero.
@visibleForTesting
Duration clipOffsetOfSequence(List<IndexedAudioSource> sequence, int? index) {
  if (index == null || index < 0 || index >= sequence.length) return Duration.zero;
  final s = sequence[index];
  return s is ClippingAudioSource ? (s.start ?? Duration.zero) : Duration.zero;
}
