import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../models/lyrics_entry.dart';
import '../../presentation/share_card/lyric_share.dart';
import '../../providers/music_provider.dart';
import '../../services/lyrics/lyric_clock.dart';
import '../../services/lyrics/lyric_sub_line.dart';
import '../../services/lyrics/lyric_sweep.dart';
import '../../services/lyrics/lyrics_translation_service.dart';
import '../../services/screen_reader.dart';
import '../../widgets/lyric_line/lyric_line_geometry.dart'
    show readsFromRight;
import '../components/m3_empty.dart';
import '../components/m3_loading_indicator.dart';
import '../components/m3_snack.dart';
import '../motion/m3_spring.dart';
import '../pages/more/m3_replay_share_page.dart' show M3SharePicturePage;
import '../sheets/m3_song_sheets.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_lyric_row.dart';
import 'm3_lyrics_controls.dart';

/// The words of the playing song, followed in time. Draws no background, header
/// or playback controls: the player has those.
///
/// The ends under [padding] are painted over with `surface`, so whatever the
/// player shows there has to be above this view.
class M3LyricsView extends StatefulWidget {
  const M3LyricsView({
    super.key,
    required this.clock,
    this.padding = EdgeInsets.zero,
    this.onUserScroll,
    this.away = kAlwaysDismissedAnimation,
    this.awayFade = kAlwaysDismissedAnimation,
  });

  /// The player's one clock; not owned here.
  final LyricClock clock;

  /// Kept clear at the ends of the list, such as for the header.
  final EdgeInsets padding;

  /// A finger moved the words: true away from the start, false towards it.
  final ValueChanged<bool>? onUserScroll;

  /// How far what the player shows over the ends has stepped away, 0 to 1: the
  /// words then run on under [padding], and the tools here go too.
  final ValueListenable<double> away;

  /// The same for opacity, on its own spring.
  final ValueListenable<double> awayFade;

  /// How long after the finger is gone before the list follows again.
  static const Duration resumeAfter = M3Motion.wordsRest;

  @override
  State<M3LyricsView> createState() => _M3LyricsViewState();
}

/// Where the sung line sits, as a share of the free height.
const double _anchorAt = .3;

/// Height of the fade over each end of the list: more than a line, so that no
/// word ends in a hard edge.
const double _fadeHeight = 56;

/// What the tools over the end of the list take from it, so that no line has
/// them on top.
const double _toolsHeight = 72;

/// What stays solid by a system bar when the player's controls are away.
const double _barClear = 12;

/// What a row keeps empty over and under its words.
const double _rowPadding = 10;

/// How far the list slides in after a jump to a line it had not built.
const double _slide = 96;

/// How long before a line is sung the list sets off for it, so that it has
/// arrived when the singing starts.
const int _leadMs = 300;

/// Seconds of its speed a following row hangs behind, per row.
const double _trailShare = .008;

final RegExp _instrumentalWord =
    RegExp(r'^\W*instrumental\W*$', caseSensitive: false);

class _M3LyricsViewState extends State<M3LyricsView>
    with TickerProviderStateMixin {
  // ── What the provider says ──
  MusicProvider? _provider;
  String? _trackId;
  List<LyricsEntry>? _lyrics;
  bool _loading = false;
  String? _error;
  bool _offline = false;

  /// New words get new row states.
  int _words = 0;
  bool _synced = false;
  bool _instrumental = false;

  // ── The line ──
  int _active = -1;

  /// The line the list goes to: [_active], or the next one just before it.
  int _ahead = -1;

  /// The row the list is built around.
  int _anchor = 0;

  /// New slivers after the anchor moves: the old ones remember where their
  /// rows were, counted from the old anchor.
  int _layouts = 0;

  /// The row the list is heading for.
  int _target = 0;

  // ── The list ──
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);
  final GlobalKey _viewport = GlobalKey();
  final Map<int, BuildContext> _rows = {};
  double _anchorPx = 0;

  late final M3Spring _travel =
      M3Spring(vsync: this, tolerance: M3Spring.pixels)..addListener(_onTravel);
  final ValueNotifier<double> _trail = ValueNotifier(0);
  late final M3Spring _listFade = M3Spring(vsync: this, value: 1);
  late final M3Spring _subFade = M3Spring(vsync: this, value: 1);

  /// The rows are about to be laid out around another line.
  bool _relaying = false;
  bool _travelQueued = false;

  // ── Following ──
  bool _following = true;
  int _pointers = 0;
  Timer? _resumeTimer;
  bool _ticking = true;
  bool _reader = false;
  bool _listening = false;

  // ── Translation and romanization ──
  final SubLineController _sub = SubLineController();
  List<String>? _subLines;
  SubLineMode _subMode = SubLineMode.original;
  SubLineMode? _subLoading;

  bool get _followsSong => _synced && _following && !_reader;

  @override
  void initState() {
    super.initState();
    _sub.addListener(_onSub);
    ScreenReader.instance.changes.addListener(_onReader);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final provider = _provider;
      if (!mounted || provider == null || provider.currentTrack == null) return;
      // The provider fetches on a new song; this is for one it never asked.
      if (provider.currentLyrics == null &&
          !provider.isLoadingLyrics &&
          provider.lyricsError == null) {
        provider.fetchLyrics();
      }
    });
  }

  /// A screen reader turned on or off while the words are up.
  void _onReader() {
    final reader = ScreenReader.instance.isOn(context);
    if (reader == _reader) return;
    setState(() => _reader = reader);
    if (reader) {
      _resumeTimer?.cancel();
      // Where the words are, they stay.
      _travel.jumpTo(_travel.value);
      _trail.value = 0;
    } else if (_followsSong) {
      _travelSoon();
    } else {
      _armResume();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = Provider.of<MusicProvider>(context, listen: false);
    if (!identical(provider, _provider)) {
      _provider?.removeListener(_onProvider);
      _provider = provider..addListener(_onProvider);
      _adopt();
    }
    _reader = ScreenReader.instance.isOn(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    if (ticking != _ticking) {
      _ticking = ticking;
      _syncClock();
      // The song moved on unseen: be there in this frame, not one after it.
      if (ticking && _followsSong) _restart();
    }
    _syncClock();
  }

  @override
  void didUpdateWidget(M3LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.clock, widget.clock)) {
      if (_listening) oldWidget.clock.removeListener(_onClock);
      _listening = false;
      _syncClock();
    }
    // The anchor moved with it.
    if (oldWidget.padding != widget.padding && _followsSong) _travelSoon();
  }

  @override
  void dispose() {
    ScreenReader.instance.changes.removeListener(_onReader);
    if (_listening) widget.clock.removeListener(_onClock);
    _provider?.removeListener(_onProvider);
    _resumeTimer?.cancel();
    _sub
      ..removeListener(_onSub)
      ..dispose();
    _travel.dispose();
    _trail.dispose();
    _listFade.dispose();
    _subFade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── The provider ──

  void _onProvider() {
    if (mounted && _adopt()) setState(() {});
  }

  /// Takes in what the provider says now. False when nothing here changed.
  bool _adopt() {
    final provider = _provider!;
    final id = provider.currentTrack?.id;
    final lyrics = provider.currentLyrics;
    final loading = provider.isLoadingLyrics;
    final error = provider.lyricsError;
    final offline = provider.isOfflineMode;
    if (id == _trackId &&
        identical(lyrics, _lyrics) &&
        loading == _loading &&
        error == _error &&
        offline == _offline) {
      return false;
    }
    _loading = loading;
    _error = error;
    _offline = offline;
    if (id != _trackId) {
      _trackId = id;
      _following = true;
      _resumeTimer?.cancel();
      _sub.onTrackChanged(id ?? '');
      _restart();
    }
    if (!identical(lyrics, _lyrics)) _take(lyrics);
    return true;
  }

  void _take(List<LyricsEntry>? lyrics) {
    final replaced = _lyrics != null && lyrics != null;
    _lyrics = lyrics;
    _words++;
    final some = lyrics != null && lyrics.isNotEmpty;
    _synced = some && lyrics.any((e) => e.timeMs > 0);
    _instrumental = some &&
        lyrics.every(
            (e) => e.isMusicalBreak || _instrumentalWord.hasMatch(e.text));
    // A translation of the old words is not one of these.
    if (some && !_sub.matchesLyrics(lyrics)) _sub.onSourceChanged();
    _subLines = some ? _sub.displayedLinesFor(lyrics) : null;
    _restart();
    _syncClock();
    if (replaced) {
      _listFade.jumpTo(0);
      _listFade.animateTo(1, M3Motion.expressive.effectsDefault);
    }
  }

  /// Puts the list on the sung line at once.
  void _restart() {
    final lyrics = _lyrics;
    _active = _synced && lyrics != null
        ? activeLineIndex(lyrics, widget.clock.positionMs)
        : -1;
    _ahead = _active;
    _anchor = _target = math.max(0, _active);
    _settleAt(0);
  }

  /// The list is rebuilt around [_anchor], standing at [pixels].
  void _settleAt(double pixels) {
    if (pixels == 0 && _synced) _clearSoon();
    _layouts++;
    // Set first: the spring speaks as it jumps, and the rows are not there yet.
    _relaying = _scroll.hasClients;
    _travel.jumpTo(pixels);
    _trail.value = 0;
    if (!_scroll.hasClients) return;
    _scroll.position.correctPixels(pixels);
    WidgetsBinding.instance.addPostFrameCallback((_) => _relaying = false);
  }

  /// How far over the anchor row [index] has to stand, so that a tall one
  /// does not end under the lower fade. Never into the upper one.
  double _lift(int index) {
    final box = _rows[index]?.findRenderObject();
    if (!_synced || box is! RenderBox || !box.hasSize) return 0;
    final padding = widget.padding;
    final clear = _scroll.position.viewportDimension -
        padding.bottom -
        _toolsHeight -
        _fadeHeight;
    final over = _anchorPx + box.size.height - _rowPadding - clear;
    final most = _anchorPx + _rowPadding - padding.top - _fadeHeight;
    return over.clamp(0.0, math.max(0.0, most));
  }

  /// A list just put on a line stands at the anchor: a tall one is moved up.
  void _clearSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_pointers > 0 || !_followsSong || _travel.isAnimating) return;
      final top = _rowTop(_target);
      if (top == null || _lift(_target) == 0) return;
      final to = _scroll.position.pixels + top - _anchorPx + _lift(_target);
      _travel.jumpTo(to);
      _scroll.position.jumpTo(to);
    });
  }

  // ── The clock ──

  void _syncClock() {
    final want = _ticking && _synced && !_instrumental;
    if (want == _listening) {
      return;
    }
    _listening = want;
    if (want) {
      widget.clock.addListener(_onClock);
      _ahead = _active = activeLineIndex(_lyrics!, widget.clock.positionMs);
    } else {
      widget.clock.removeListener(_onClock);
    }
  }

  void _onClock() {
    final lyrics = _lyrics;
    if (!mounted || lyrics == null) return;
    final now = widget.clock.positionMs;
    final ahead = activeLineIndex(lyrics, now + _leadMs);
    final setOff = ahead != _ahead;
    _ahead = ahead;
    final active = activeLineIndex(lyrics, now);
    if (active != _active) setState(() => _active = active);
    if (setOff && _followsSong) _travelSoon();
  }

  // ── Travel ──

  /// After the next frame, with the rows laid out as they are now.
  void _travelSoon({bool animate = true}) {
    if (_travelQueued) return;
    _travelQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _travelQueued = false;
      if (mounted) _travelNow(animate);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// Where row [index] starts, from the top of the view. Null if not built.
  double? _rowTop(int index) {
    final box = _rows[index]?.findRenderObject();
    final viewport = _viewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: viewport).dy;
  }

  void _travelNow(bool animate) {
    final lyrics = _lyrics;
    if (lyrics == null || lyrics.isEmpty || !_scroll.hasClients) return;
    // A finger has the list.
    if (_pointers > 0) return;
    final index = math.max(0, _ahead);
    final forward = index > _target;
    final motion = M3Motion.of(context);
    final still = !animate || motion.reduced;
    final position = _scroll.position;
    final top = _rowTop(index);
    setState(() => _target = index);

    if (top == null) {
      setState(() => _anchor = index);
      final from = still ? 0.0 : (forward ? -_slide : _slide);
      _settleAt(from);
      if (from != 0) _travel.animateTo(0, motion.spatialDefault);
      return;
    }
    final to = position.pixels + top - _anchorPx + _lift(index);
    if (still) {
      _travel.jumpTo(to);
      _trail.value = 0;
      position.jumpTo(to);
      return;
    }
    // From where the list is, unless it is already moving.
    if (!_travel.isAnimating) _travel.jumpTo(position.pixels);
    _travel.animateTo(to, motion.spatialDefault);
  }

  void _onTravel() {
    if (_relaying || !_scroll.hasClients || !_travel.isAnimating) {
      // At rest the spring has one last step to give.
      if (!_relaying && _scroll.hasClients && _travel.velocity == 0) {
        _arrive();
      }
      return;
    }
    final position = _scroll.position;
    // Rows between here and there may still be changing height.
    final top = _rowTop(_target);
    if (top != null) {
      final to = position.pixels + top - _anchorPx + _lift(_target);
      if ((to - _travel.target).abs() > 1) {
        _travel.animateTo(to, M3Motion.of(context).spatialDefault);
      }
    }
    position.jumpTo(_travel.value);
    _trail.value = _travel.velocity * _trailShare;
  }

  void _arrive() {
    _trail.value = 0;
    if (_pointers > 0 || !_following) return;
    final position = _scroll.position;
    if ((position.pixels - _travel.value).abs() > .01) {
      position.jumpTo(_travel.value);
    }
  }

  /// Keeps the sung line still while the lines above it change height.
  void _pin() {
    if (!_followsSong) return;
    _anchor = _target = math.max(0, _active);
    _settleAt(0);
  }

  // ── The finger ──

  /// How much of each end of the view shows nothing of the lines under it.
  double _hiddenTop = 0, _hiddenFoot = 0;

  /// The last touch was on such a part: a line there is not what was meant.
  bool _touchedHidden = false;

  void _down(PointerDownEvent event) {
    final gone = widget.away.value;
    final height = context.size?.height ?? double.infinity;
    final at = event.localPosition.dy;
    double left(double solid, double keep) =>
        solid - math.max(0.0, solid - keep) * gone;
    _touchedHidden = at < left(_hiddenTop, _barClear) ||
        at > height - left(_hiddenFoot, _resumeShown ? _toolsHeight : _barClear);
    _pointers++;
    _resumeTimer?.cancel();
    _travel.jumpTo(_travel.value);
    _trail.value = 0;
  }

  void _up(PointerEvent event) {
    _pointers = math.max(0, _pointers - 1);
    // Once the line under it has been told: a screen reader taps without one.
    scheduleMicrotask(() => _touchedHidden = false);
    if (_pointers > 0) return;
    if (!_following) {
      _armResume();
    } else if (_followsSong) {
      _travelSoon();
    }
  }

  void _armResume() {
    _resumeTimer?.cancel();
    if (_reader) return;
    _resumeTimer = Timer(M3LyricsView.resumeAfter, _resume);
  }

  void _resume() {
    _resumeTimer?.cancel();
    if (!mounted) return;
    if (!_following) setState(() => _following = true);
    _travelSoon();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is UserScrollNotification) {
      final direction = notification.direction;
      if (direction == ScrollDirection.idle) return false;
      widget.onUserScroll?.call(direction == ScrollDirection.reverse);
      if (!_synced) return false;
      _travel.jumpTo(_scroll.position.pixels);
      _trail.value = 0;
      if (_following) setState(() => _following = false);
      // A mouse wheel has no finger to lift.
      if (_pointers == 0) _armResume();
    } else if (notification is ScrollEndNotification &&
        !_following &&
        _pointers == 0) {
      _armResume();
    }
    return false;
  }

  /// The line as a picture to share.
  void _share(List<LyricsEntry> lyrics, int index) {
    final track = context.read<MusicProvider>().currentTrack;
    final picture = track == null ? null : lyricPicture(track, lyrics, index);
    if (picture != null) M3SharePicturePage.open(context, picture);
  }

  void _seek(int index) {
    final lyrics = _lyrics;
    if (lyrics == null || index >= lyrics.length) return;
    final time = lyrics[index].timeMs;
    // Announced, so the words may go backwards.
    widget.clock.jump(time);
    _provider!.seekTo(Duration(milliseconds: time));
    _resumeTimer?.cancel();
    setState(() {
      _following = true;
      _ahead = _active = index;
    });
    _travelSoon();
  }

  // ── Translation and romanization ──

  void _onSub() {
    final lyrics = _lyrics;
    final lines = lyrics == null ? null : _sub.displayedLinesFor(lyrics);
    final mode = _sub.mode;
    final loading = _sub.loadingMode;
    // The controller also speaks on every frame of its own reveal.
    if (!mounted ||
        (identical(lines, _subLines) &&
            mode == _subMode &&
            loading == _subLoading)) {
      return;
    }
    if (!identical(lines, _subLines)) {
      _pin();
      _subFade.jumpTo(0);
      if (lines != null) {
        _subFade.animateTo(1, M3Motion.of(context).effectsDefault);
      }
    }
    setState(() {
      _subLines = lines;
      _subMode = mode;
      _subLoading = loading;
    });
  }

  Future<void> _toggle(SubLineMode mode) async {
    final lyrics = _lyrics;
    final track = _trackId;
    if (lyrics == null || track == null) return;
    // Read on every tap, so a change in Settings counts at once.
    final language = await LyricsTranslationService.instance.targetLanguage();
    if (!mounted || !identical(lyrics, _lyrics)) return;
    final outcome = await _sub.toggle(
      mode,
      trackKey: track,
      sourceLines: [for (final entry in lyrics) entry.text],
      targetLanguage: language,
    );
    if (!mounted) return;
    final roman = mode == SubLineMode.romanized;
    final message = switch (outcome) {
      SubLineTap.sameLanguage => roman
          ? 'These lyrics already use Latin characters'
          : 'Already in ${LyricsTranslationService.languageName(language)}',
      SubLineTap.unavailable => roman
          ? 'Romanization is unavailable for these lyrics'
          : 'Translation is unavailable right now',
      _ => null,
    };
    if (message != null && ScaffoldMessenger.maybeOf(context) != null) {
      showM3Snack(context, message: message);
    }
  }

  String? _subAt(int index) {
    final lines = _subLines;
    if (lines == null || index >= lines.length) return null;
    final text = lines[index].trim();
    if (text.isEmpty ||
        text.toLowerCase() == _lyrics![index].text.trim().toLowerCase()) {
      return null;
    }
    return text;
  }

  void _retry() =>
      _provider!.fetchLyrics(forceRefresh: true, skipLyricsCache: true);

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    if (_trackId == null) return const SizedBox.expand();
    final lyrics = _lyrics;
    final empty = lyrics == null || lyrics.isEmpty;
    // Null lyrics with no verdict yet are still on their way.
    final waiting =
        empty && (_loading || (lyrics == null && _error == null && !_offline));
    final words = !empty && !_instrumental;

    final Widget content;
    if (waiting) {
      content = const SizedBox.expand();
    } else if (words) {
      content = _list(context, lyrics);
    } else {
      content = Padding(padding: widget.padding, child: _nothing(empty));
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        M3LoadingGate(loading: waiting, child: content),
        PositionedDirectional(
          start: 16,
          end: 16,
          bottom: widget.padding.bottom + 12,
          // Down with what was under them, when that steps away.
          child: ValueListenableBuilder<double>(
            valueListenable: widget.away,
            builder: (context, away, child) => Transform.translate(
              offset: Offset(0, widget.padding.bottom * away),
              child: child,
            ),
            // Side by side, so that neither lies on the words.
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: M3LyricsResume(
                      visible: _resumeShown,
                      label: _reader ? 'Current line' : 'Resume',
                      onPressed: _resume,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<double>(
                  valueListenable: widget.awayFade,
                  builder: (context, away, child) => IgnorePointer(
                    ignoring: away > .5,
                    child: Opacity(
                        opacity: (1 - away).clamp(0.0, 1.0), child: child),
                  ),
                  child: M3LyricsControls(
                    transforms: words,
                    mode: _subMode,
                    loading: _subLoading,
                    onToggle: _toggle,
                    onSource: () => showM3LyricsSourceSheet(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool get _resumeShown =>
      _synced && !_instrumental && (!_following || _reader);

  Widget _nothing(bool empty) {
    if (!empty) {
      return const M3Empty(
        icon: Icons.music_note_rounded,
        title: 'Instrumental',
        message: 'There are no words in this song.',
      );
    }
    if (_offline) {
      return M3Empty(
        icon: Icons.cloud_off_rounded,
        title: 'You are offline',
        message: 'Connect to find lyrics.',
        actionLabel: 'Retry',
        onAction: _retry,
      );
    }
    final error = _error;
    if (error != null && !error.startsWith('No lyrics')) {
      return M3Empty.error(
        title: 'Could not load lyrics',
        message: 'Check your connection and try again.',
        actionLabel: 'Retry',
        onAction: _retry,
      );
    }
    return M3Empty(
      icon: Icons.lyrics_outlined,
      title: 'No lyrics found',
      message: 'Try again, or pick another source.',
      actionLabel: 'Retry',
      onAction: _retry,
    );
  }

  Widget _list(BuildContext context, List<LyricsEntry> lyrics) {
    final surface = Theme.of(context).colorScheme.surface;
    final padding = widget.padding;

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        _anchorPx = _synced
            ? padding.top + math.max(0.0, height - padding.vertical) * _anchorAt
            : padding.top + _fadeHeight;
        _anchorPx = _anchorPx.clamp(0.0, height);
        final anchor = _anchor.clamp(0, lyrics.length - 1);
        final sides = EdgeInsets.only(left: padding.left, right: padding.right);
        _hiddenTop = padding.top;
        _hiddenFoot = padding.bottom + _toolsHeight;

        final list = CustomScrollView(
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          anchor: height > 0 ? _anchorPx / height : 0,
          center: ValueKey(_layouts),
          slivers: [
            // Grows upwards from the anchor.
            SliverPadding(
              key: ValueKey(-1 - _layouts),
              // So that the first line can come down to the anchor too.
              padding: sides + EdgeInsets.only(top: _anchorPx),
              sliver: SliverList.builder(
                itemCount: anchor,
                itemBuilder: (context, i) => _row(lyrics, anchor - 1 - i),
              ),
            ),
            SliverPadding(
              key: ValueKey(_layouts),
              padding: sides +
                  EdgeInsets.only(
                    // Room for the last line to reach the anchor.
                    bottom: _synced ? height - _anchorPx : padding.bottom + 128,
                  ),
              sliver: SliverList.builder(
                itemCount: lyrics.length - anchor,
                itemBuilder: (context, i) => _row(lyrics, anchor + i),
              ),
            ),
          ],
        );

        // [solid] of the page's colour from an end, then the fade; only
        // [keep] of it stays when the controls are away.
        Widget fade(double solid, double keep, {required bool fromTop}) {
          final h = solid + _fadeHeight;
          final away = math.max(0.0, solid - keep);
          return Positioned(
            top: fromTop ? 0 : null,
            bottom: fromTop ? null : 0,
            left: 0,
            right: 0,
            height: h,
            child: IgnorePointer(
              child: ValueListenableBuilder<double>(
                valueListenable: widget.away,
                builder: (context, gone, child) => Transform.translate(
                  offset: Offset(0, (fromTop ? -away : away) * gone),
                  child: child,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: fromTop
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      end: fromTop
                          ? Alignment.bottomCenter
                          : Alignment.topCenter,
                      colors: [surface, surface, surface.withValues(alpha: 0)],
                      stops: [0, solid / h, 1],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _listFade,
              builder: (context, opacity, child) =>
                  Opacity(opacity: opacity.clamp(0.0, 1.0), child: child),
              child: Listener(
                onPointerDown: _down,
                onPointerUp: _up,
                onPointerCancel: _up,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: KeyedSubtree(key: _viewport, child: list),
                  ),
                ),
              ),
            ),
            fade(padding.top, _barClear, fromTop: true),
            fade(
              padding.bottom + _toolsHeight,
              _resumeShown ? _toolsHeight : _barClear,
              fromTop: false,
            ),
          ],
        );
      },
    );
  }

  /// The way a line is read. One without words, a break, goes with the line
  /// after it, or before it at the end.
  static TextDirection _directionAt(List<LyricsEntry> lyrics, int index) {
    bool words(LyricsEntry e) => !e.isMusicalBreak && e.text.trim().isNotEmpty;
    final line = lyrics.skip(index).where(words).firstOrNull ??
        lyrics.take(index).where(words).lastOrNull;
    return line != null && readsFromRight(line.text)
        ? TextDirection.rtl
        : TextDirection.ltr;
  }

  Widget _row(List<LyricsEntry> lyrics, int index) {
    final entry = lyrics[index];
    final next = index + 1 < lyrics.length
        ? lyrics[index + 1].timeMs
        : entry.timeMs + 4000;
    final int sung = math.max(0, _active);
    final row = M3LyricRow(
      key: ValueKey((_words, index)),
      index: index,
      entry: entry,
      direction: _directionAt(lyrics, index),
      endMs: next,
      clock: widget.clock,
      synced: _synced,
      active: _synced && index == _active,
      distance: (index - sung).abs(),
      browsing: !_following,
      ticking: _ticking,
      sub: _subAt(index),
      subFade: _subFade,
      trail: _trail,
      trailSteps: (index - _target).clamp(0, 4),
      onSeek: _synced
          ? () {
              if (!_touchedHidden) _seek(index);
            }
          : null,
      onShare: () {
        if (!_touchedHidden) _share(lyrics, index);
      },
      onMount: (i, context) => _rows[i] = context,
      onUnmount: (i, context) {
        if (identical(_rows[i], context)) _rows.remove(i);
      },
    );
    if (_synced || index != 0) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Directionality(
            textDirection: _directionAt(lyrics, 0),
            child: Text(
              'Not synced',
              style: M3Type.of(context).baseline.labelLarge!.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        ),
        row,
      ],
    );
  }
}
