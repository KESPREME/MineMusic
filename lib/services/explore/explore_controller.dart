import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_memory.dart';
import 'package:music_streaming_app/services/explore/explore_policy.dart';
import 'package:music_streaming_app/services/explore/explore_session.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';

/// Fetches one batch of candidate sources. [anchor] is the track the user
/// is currently on (seed chain); null on cold start.
typedef ExploreSourceFetcher = Future<ExploreSources> Function(Track? anchor);

/// Starts playback for [track] with [upcoming] as queue context.
typedef ExplorePlayer = Future<void> Function(
    Track track, List<Track> upcoming);

/// Artist-level implicit feedback sink (existing RecommendationService).
typedef ExploreSwipeFeedback = void Function(String artistName,
    {required bool wasAccepted});

/// The place a feed was left at, for the next one: a closed page is opened
/// again where it was, for as long as [ExploreController.keepPlaceFor].
class ExplorePlace {
  ExploreSession? session;

  /// When its last card settled.
  DateTime? settledAt;
}

/// Orchestrates the Explore stream: session state, autoplay-on-settle,
/// generation-race protection, refill and implicit feedback.
///
/// Playback itself is NOT owned here — [ExplorePlayer] routes into the
/// proven MusicProvider pipeline (spec: no second playback system).
class ExploreController extends ChangeNotifier {
  ExploreController({
    required ExploreEngine engine,
    required ExploreSourceFetcher fetchSources,
    required ExplorePlayer play,
    required TasteProfile Function() profileProvider,
    required ExploreSwipeFeedback recordSwipeOutcome,
    required bool Function(String trackId) isCurrentTrack,
    bool Function(String trackId)? isPlayingTrack,
    required void Function(bool enabled) onAutoplayChanged,
    this.autoplayEnabled = true,
    ExploreSession? existingSession,
    ExploreMemory? memory,
    ExplorePlace? place,
    Track? Function()? nowPlaying,
    String Function()? identity,
    this.identityChanges,
    DateTime Function()? now,
  })  : _engine = engine,
        _fetchSources = fetchSources,
        _play = play,
        _profileProvider = profileProvider,
        _recordSwipeOutcome = recordSwipeOutcome,
        _isCurrentTrack = isCurrentTrack,
        _isPlayingTrack = isPlayingTrack,
        _onAutoplayChanged = onAutoplayChanged,
        _memory = memory,
        _place = place,
        _nowPlaying = nowPlaying,
        _identity = identity ?? _nobody,
        _now = now ?? DateTime.now,
        _session = existingSession {
    _startedFor = existingSession?.identity;
    if (existingSession?.active != null) _settledAt = _now();
    if (existingSession == null) _takeUpPlace();
  }

  static String _nobody() => 'anon';

  /// How long after its last settled card a feed is come back to where it was.
  static const keepPlaceFor = Duration(minutes: 10);

  final ExploreEngine _engine;
  final ExploreSourceFetcher _fetchSources;
  final ExplorePlayer _play;
  final TasteProfile Function() _profileProvider;
  final ExploreSwipeFeedback _recordSwipeOutcome;
  final bool Function(String trackId) _isCurrentTrack;
  final bool Function(String trackId)? _isPlayingTrack;
  final void Function(bool enabled) _onAutoplayChanged;

  /// What was shown lately, over launches; null remembers nothing.
  final ExploreMemory? _memory;

  final ExplorePlace? _place;

  /// The song the player is playing, null when stopped or paused.
  final Track? Function()? _nowPlaying;

  /// The account and channel on now, and what tells of a change.
  final String Function() _identity;
  final Listenable? identityChanges;
  final DateTime Function() _now;

  /// Who the latest session was asked for.
  String? _startedFor;
  bool _leads = true;
  bool _closed = false;

  ExploreSession? _session;
  bool autoplayEnabled = true;
  bool _isLoading = false;
  bool _isRefilling = false;
  bool _exhausted = false;
  int _emptyStreak = 0;
  String? _error;
  int _playbackGeneration = 0;

  /// The latest request for a session. An older one that answers late has
  /// nothing to say any more.
  int _sessionRun = 0;
  bool _disposed = false;
  /// When the last card settled, and since when its dwell is counted.
  DateTime? _settledAt;
  DateTime? _lastSettledAt;
  DateTime? _lastRefillAttemptAt;
  static const Duration _minRefillInterval = Duration(seconds: 25);
  static const Duration _failureCooldown = Duration(seconds: 30);

  ExploreSession? get session => _session;
  bool get isLoading => _isLoading;
  bool get isRefilling => _isRefilling;
  bool get exhausted => _exhausted;
  String? get error => _error;
  int get playbackGeneration => _playbackGeneration;
  Track? get activeTrack => _session?.active?.track;

  /// The song the feed has just asked the player for, until the player has it
  /// or could not take it: its button does not offer to play it meanwhile.
  String? get startingId => _startingId;
  String? _startingId;

  /// Whether the feed moves on by itself when a song ends. Not while it rests
  /// on the song the listener already had going, nor after the player has gone
  /// on to something else: their queue is left alone until they swipe.
  bool get leadsPlayback => _leads;

  /// The session on show was asked for by another account or channel.
  bool get outdated => _startedFor != null && _startedFor != _identity();

  bool get _leftLongAgo =>
      _settledAt != null && _now().difference(_settledAt!) > keepPlaceFor;

  void _takeUpPlace() {
    final kept = _place?.session;
    final at = _place?.settledAt;
    if (kept == null || at == null || kept.active == null) return;
    if (kept.identity != _identity()) return;
    if (_now().difference(at) > keepPlaceFor) return;
    _session = kept;
    _startedFor = kept.identity;
    _settledAt = at;
    _yieldToPlayer();
  }

  /// A song that is not the card's, or one the listener had going before the
  /// feed, is not the feed's to end.
  void _yieldToPlayer() {
    final card = _session?.active;
    if (card == null) return;
    if (card.reason == CandidateReason.playingNow ||
        !_isCurrentTrack(card.track.id)) {
      _leads = false;
    }
  }

  /// Call only with the feed on screen and not being dragged. Starts anew when
  /// the session is another account's, or, [returning] to the feed, when it was
  /// left longer than [keepPlaceFor] ago; otherwise the place is kept.
  /// [quietly], when it is the app that came back and not the listener who
  /// opened the feed: the new cards are there, and nothing starts to play.
  Future<void> renew(
      {Track? seed, bool returning = false, bool quietly = false}) async {
    if (_closed) return;
    if (outdated) {
      return start(seed: seed, forceNew: true, quietly: quietly);
    }
    if (!returning) return;
    if (_session == null) {
      if (!_isLoading) await start(seed: seed, quietly: quietly);
      return;
    }
    if (_leftLongAgo) {
      return start(seed: seed, forceNew: true, quietly: quietly);
    }
    _yieldToPlayer();
  }

  /// The page is gone: a load still on its way is nobody's.
  void close() {
    _closed = true;
    autoplayEnabled = false;
    _sessionRun++;
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionRun++;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> start(
      {Track? seed, bool forceNew = false, bool quietly = false}) async {
    // Restore (spec #122): an existing, non-exhausted session returns
    // as-is; an explicit new session request rebuilds (spec #68).
    if (_closed) return;
    final who = _identity();
    if (_session != null &&
        _session!.items.isNotEmpty &&
        _session!.identity == who &&
        !_exhausted &&
        !forceNew) {
      // Left before its songs had come: they are asked for again.
      if (_session!.items.last.reason == CandidateReason.playingNow) {
        await _maybeRefill();
      }
      return;
    }
    // Another account's session is not added to.
    if (_session != null && _session!.identity != who) forceNew = true;
    _startedFor = who;
    // A refresh asks for other songs than the ones it replaces.
    final replaced =
        forceNew ? {...?_session?.shownItemIds} : const <String>{};
    if (forceNew) {
      _session = null;
      _place?.session = null;
      _settledAt = null;
    }
    if (_session == null) {
      // What the feed before ran into says nothing about this one.
      _exhausted = false;
      _emptyStreak = 0;
      _lastRefillAttemptAt = null;
    }
    final gen = ++_playbackGeneration;
    final run = ++_sessionRun;
    _isLoading = true;
    _isRefilling = false;
    _error = null;
    _leads = true;
    // What is playing opens the feed, so that opening it changes nothing; and
    // at once, for it needs no waiting for.
    final playing = _session == null ? _nowPlaying?.call() : null;
    if (playing != null) {
      _session = ExploreSession(
        sessionId: _nextSessionId(),
        startedAt: _now(),
        seed: seed,
        identity: who,
      )..appendBatch([
          ExploreItem(
            track: playing,
            reason: CandidateReason.playingNow,
            score: 0,
            source: 'playing',
          ),
        ]);
      _isLoading = false;
      _isRefilling = true;
      unawaited(_settle(0));
    }
    notifyListeners();
    try {
      final sources = await _fetchSources(seed);
      await _memory?.load(who);
      if (run != _sessionRun) return;
      // The account changed while its songs were on the way.
      if (who != _identity()) {
        return await start(seed: seed, forceNew: true, quietly: quietly);
      }
      _session ??= ExploreSession(
        sessionId: _nextSessionId(),
        startedAt: _now(),
        seed: seed,
        identity: who,
      );
      List<ExploreItem> draw(Set<String> exclude) => _engine.generate(
            profile: _profileProvider(),
            sources: sources,
            exclude: {
              ..._session!.shownItemIds,
              if (seed != null) seed.id,
              if (playing != null) ...[
                playing.id,
                MusicQualityFilter.songKey(playing),
              ],
              ...exclude,
            },
            recent: _memory?.recentAges(who) ?? const {},
            limit: ExplorePolicy.initialBatch,
            generation: _session!.generation,
          );
      var items = draw(replaced);
      if (items.isEmpty && replaced.isNotEmpty) items = draw(const {});
      _session!.appendBatch(items);
      _isLoading = false;
      _isRefilling = false;
      if (_session!.items.isEmpty) {
        _exhausted = true;
        _error = 'Nothing new right now';
      } else if (_dropLoneCard('Nothing new right now')) {
        return;
      }
      notifyListeners();
      // Autoplay page 0 for a fresh session (page-settle semantics). Not over
      // a song the listener started while its songs were on the way.
      if (_session!.items.isNotEmpty && _session!.currentIndex < 0) {
        await _settle(0,
            quietly: quietly || (playing == null && _nowPlaying?.call() != null));
      }
      _log('EXPLORE_SESSION session=${_session!.sessionId} '
          'seed=${seed?.trackName ?? 'none'} candidates=${items.length} '
          'current=${_session!.currentIndex} '
          'remaining=${_session!.remaining.length} '
          'gen=$gen exhausted=$_exhausted');
    } catch (e) {
      if (run != _sessionRun) return;
      _isLoading = false;
      _isRefilling = false;
      _dropLoneCard('Could not load Explore');
      _error = 'Could not load Explore';
      _log('EXPLORE_SESSION start failed: $e');
      notifyListeners();
    }
  }

  /// THE hot path. Called when a page settles (never mid-drag).
  Future<void> settle(int index) => _settle(index);

  /// The card of the song that was playing, with nothing to follow it, is not a
  /// feed and cannot be swiped out of: [why] is shown in its place, with a way
  /// to try again. False when the feed is more than that.
  bool _dropLoneCard(String why) {
    final items = _session?.items;
    if (items == null ||
        items.length != 1 ||
        items.single.reason != CandidateReason.playingNow) {
      return false;
    }
    _session = null;
    _place?.session = null;
    _settledAt = null;
    _exhausted = true;
    _error = why;
    notifyListeners();
    return true;
  }

  Future<void> _settle(int index, {bool quietly = false}) async {
    final s = _session;
    if (_closed || s == null || s.items.isEmpty) return;
    if (index == s.currentIndex) return; // rebuild — no restart (spec #5)
    if (index < 0 || index >= s.items.length) return;

    // Implicit swipe feedback for the page just left (spec #52 — gentle).
    final prev = s.active;
    if (prev != null &&
        prev.reason != CandidateReason.playingNow &&
        _lastSettledAt != null) {
      final dwell = DateTime.now().difference(_lastSettledAt!);
      _recordSwipeOutcome(
        prev.track.artistName.split(',').first.trim(),
        wasAccepted:
            dwell.inSeconds >= ExplorePolicy.skipDwellSeconds,
      );
    }

    // The first look at the song that was already playing.
    final opening = s.currentIndex < 0 &&
        s.items[index].reason == CandidateReason.playingNow;
    s.advanceTo(index);
    final shown = s.active!.track;
    // What the listener was playing is not one of the feed's picks.
    if (s.active!.reason != CandidateReason.playingNow) {
      _memory?.record(
          shown.id, MusicQualityFilter.songKey(shown), s.identity);
    }
    _settledAt = _now();
    _lastSettledAt = DateTime.now();
    _place
      ?..session = s
      ..settledAt = _settledAt;
    // Laid out quietly it rests over what the listener has going, too.
    _leads = !opening && !quietly;
    final item = s.active!;
    _startingId = opening || quietly || !autoplayEnabled ? null : item.track.id;
    notifyListeners();

    final gen = ++_playbackGeneration;
    if (opening) return _maybeRefill();

    if (!autoplayEnabled || quietly) {
      _log('EXPLORE_ITEM rank=$index title=${item.track.trackName} '
          'reason=${item.reason} score=${item.score.toStringAsFixed(2)} '
          'autoplay=off');
      return;
    }

    final isAlreadyPlaying = _isCurrentTrack(item.track.id) &&
        (_isPlayingTrack?.call(item.track.id) ?? true);
    if (isAlreadyPlaying) {
      _startingId = null;
      // Same track already actively playing — never restart mid-stride.
      _log('EXPLORE_PREFETCH prepared=[$index] mediaResolved=skip '
          'already-playing');
      return;
    }

    final upcoming =
        s.upcoming(count: 4).map((i) => i.track).toList();
    try {
      _log('EXPLORE_PLAY title=${item.track.trackName} gen=$gen');
      await _play(item.track, upcoming);
      if (gen != _playbackGeneration) return;
      _log('EXPLORE_ITEM rank=$index title=${item.track.trackName} '
          'artist=${item.track.artistName} reason=${item.reason.name} '
          'score=${item.score.toStringAsFixed(2)} '
          'confidence=${item.confidence.toStringAsFixed(2)}');
    } catch (e) {
      if (gen == _playbackGeneration) {
        _error = 'Playback failed — swipe to continue';
        _log('EXPLORE_ITEM play failed: $e');
      }
    }
    if (gen != _playbackGeneration) return;
    _startingId = null;
    notifyListeners();
    await _maybeRefill();
  }

  Future<void> _maybeRefill({bool isTest = false}) async {
    final s = _session;
    if (s == null || _isRefilling || _exhausted || !s.needsRefill) return;
    if (_closed || s.identity != _identity()) return;

    final now = DateTime.now();
    if (!isTest && _lastRefillAttemptAt != null) {
      final cooldown = _emptyStreak > 0 ? _failureCooldown : _minRefillInterval;
      if (now.difference(_lastRefillAttemptAt!) < cooldown) {
        return;
      }
    }
    _lastRefillAttemptAt = now;
    // A feed closed, or started anew, meanwhile leaves this one no say.
    final run = _sessionRun;
    _isRefilling = true;
    notifyListeners();
    try {
      // 1. Pick a seed track from recent unexhausted items to avoid hammering an anchor with no related songs
      Track? anchor = s.active?.track;
      if (anchor == null || _emptyStreak > 0) {
        final candidates = s.items.reversed.take(6).map((i) => i.track).toList();
        if (candidates.isNotEmpty) {
          anchor = candidates[_emptyStreak % candidates.length];
        }
      }
      anchor ??= s.seed;

      final sources = await _fetchSources(anchor);
      final items = _engine.generate(
        profile: _profileProvider(),
        sources: sources,
        // The session itself never takes a song twice.
        exclude: {...s.shownItemIds, ...s.shownKeys},
        recent: _memory?.recentAges(s.identity) ?? const {},
        limit: ExplorePolicy.refillBatch,
        generation: s.generation,
      );

      // Refreshed meanwhile, or another account: these are not this session's.
      if (_closed ||
          run != _sessionRun ||
          !identical(s, _session) ||
          s.identity != _identity()) {
        return;
      }
      if (items.isEmpty) {
        _emptyStreak++;
        if (_emptyStreak >= 2) {
          _exhausted = true;
          _log('EXPLORE_SESSION sources exhausted '
              'shown=${s.shownItemIds.length}');
        }
      } else {
        _emptyStreak = 0;
        _exhausted = false;
        s.appendBatch(items);
      }
      _log('EXPLORE_PREFETCH prepared=[${s.remaining.length} ahead] '
          'refill=${items.length} remaining=${s.remaining.length} '
          'exhausted=$_exhausted');
    } catch (e) {
      if (_closed || run != _sessionRun || !identical(s, _session)) return;
      // Network hiccup: back off and don't retry in an unthrottled loop.
      _emptyStreak++;
      if (_emptyStreak >= 3) {
        _exhausted = true;
        _log('EXPLORE_SESSION sources exhausted due to errors: $e');
      }
      _log('EXPLORE_PREFETCH refill failed: $e');
    } finally {
      if (run == _sessionRun) _isRefilling = false;
    }
    if (_dropLoneCard('Nothing new right now')) return;
    notifyListeners();
  }

  /// Start a meaningfully new session (spec #68) — anchored on the
  /// current active track when present.
  Future<void> refresh() async {
    final seed = activeTrack ?? _session?.seed;
    await start(seed: seed, forceNew: true);
  }

  void toggleAutoplay() {
    autoplayEnabled = !autoplayEnabled;
    _onAutoplayChanged(autoplayEnabled);
    notifyListeners();
  }

  /// Explicit negative feedback (spec #46): record + move on. The item
  /// cannot reappear this session (shown-set) either way.
  Future<void> dislikeCurrent() async {
    final item = _session?.active;
    if (item == null) return;
    _recordSwipeOutcome(
        item.track.artistName.split(',').first.trim(),
        wasAccepted: false);
    _log('EXPLORE_SKIP title=${item.track.trackName} '
        'artist=${item.track.artistName.split(',').first.trim()}');
    final next = (_session!.currentIndex + 1);
    if (next < _session!.items.length) {
      await settle(next);
    }
  }

  /// Surface for tests/diagnostics.
  Set<String> get shownItemIds => _session?.shownItemIds ?? const {};
  List<Track> upcomingTracks({int count = ExplorePolicy.prefetchAhead}) =>
      _session?.upcoming(count: count).map((i) => i.track).toList() ??
      const [];

  /// Triggers background refill of the candidate stream when near end of loaded items.
  Future<void> maybeRefill({bool force = false}) async {
    if (force) {
      _exhausted = false;
      _emptyStreak = 0;
      _lastRefillAttemptAt = null;
    }
    await _maybeRefill();
  }

  @visibleForTesting
  Future<void> maybeRefillForTest() => _maybeRefill(isTest: true);

  @visibleForTesting
  void debugForceDwell(Duration dwell) =>
      _lastSettledAt = DateTime.now().subtract(dwell);
}

/// Explore's diagnostics: debug builds only (they ran in release on every
/// settle and refill).
void _log(String message) {
  if (kDebugMode) debugPrint(message);
}

int _lastSessionId = 0;

/// Time-based but strictly increasing: two sessions started in the same
/// millisecond (a refresh right after a start) used to share an id.
int _nextSessionId() {
  final now = DateTime.now().millisecondsSinceEpoch;
  _lastSessionId = now > _lastSessionId ? now : _lastSessionId + 1;
  return _lastSessionId;
}
