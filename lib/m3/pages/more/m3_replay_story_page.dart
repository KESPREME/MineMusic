// Replay told one fact per page. The progress controller is the only clock; it
// stops while a finger holds the page, and nothing else ticks. With the phone's
// animations off the pages are still pictures that cross-fade.

import 'package:flutter/material.dart';

import '../../../design/tokens/motion.dart';
import '../../../presentation/replay/without_mini_player.dart';
import '../../../screens/replay_story_screen.dart' show ReplayStoryScreen;
import '../../../services/replay/replay_summary.dart';
import '../../../widgets/replay/habit_emblem.dart';
import '../../../widgets/replay/held_growth.dart';
import '../../../widgets/replay/recap_charts.dart';
import '../../../widgets/replay/whole_words.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_shaped_art.dart';
import '../../motion/m3_spring.dart';
import '../../player/m3_mini_host.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import 'm3_replay_share_page.dart';
import 'm3_route.dart';

/// The whole screen is the story's: the mini player is away until it closes.
Future<void> openM3ReplayStory(BuildContext context, ReplaySummary summary) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final motion = M3Motion.of(context);
  return withoutMiniPlayer(
    context,
    () => navigator.push<void>(M3AxisRoute<void>(
      motion: motion,
      builder: (_) => M3ReplayStoryPage(summary: summary),
    )),
  );
}

class M3ReplayStoryPage extends StatefulWidget {
  const M3ReplayStoryPage(
      {super.key, required this.summary, this.pageDuration});

  final ReplaySummary summary;
  final Duration? pageDuration;

  @override
  State<M3ReplayStoryPage> createState() => _M3ReplayStoryPageState();
}

class _M3ReplayStoryPageState extends State<M3ReplayStoryPage>
    with TickerProviderStateMixin {
  late final List<String> _pages = ReplayStoryScreen.pagesFor(widget.summary);
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: widget.pageDuration ?? const Duration(seconds: 6),
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_onStatus);

  /// The first third of a page, in which its chart grows.
  late final Animation<double> _grow = _progress.drive(
      CurveTween(curve: const Interval(0, .3, curve: Motion.enter)));
  late final M3Spring _drag =
      M3Spring(vsync: this, tolerance: M3Spring.pixels);
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _progress.forward();
  }

  @override
  void dispose() {
    _progress.dispose();
    _drag.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus s) {
    if (s == AnimationStatus.completed && _index < _pages.length - 1) {
      _go(_index + 1);
    }
  }

  void _go(int i) {
    setState(() => _index = i);
    _progress.forward(from: 0);
  }

  void _next() => _index < _pages.length - 1
      ? _go(_index + 1)
      : Navigator.maybePop(context);

  void _previous() => _go(_index > 0 ? _index - 1 : 0);

  void _share() {
    _progress.stop();
    openM3ReplayShare(context, widget.summary).whenComplete(() {
      if (mounted) _progress.forward();
    });
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _story));

  Widget _story(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final page = _pages[_index];
    final tone = _Tone.of(scheme, _index);
    final ink = tone.ink;
    final s = widget.summary;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final grow =
        M3Motion.of(context).reduced ? kAlwaysCompleteAnimation : _grow;
    final decor = _decor[page];
    return Scaffold(
      backgroundColor: scheme.surface,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (d) {
          final x = d.localPosition.dx;
          final width = MediaQuery.sizeOf(context).width;
          (rtl ? width - x : x) < width / 3 ? _previous() : _next();
        },
        onLongPressStart: (_) => _progress.stop(),
        onLongPressEnd: (_) => _progress.forward(),
        onVerticalDragUpdate: (d) =>
            _drag.jumpTo((_drag.value + d.delta.dy).clamp(0.0, 400.0)),
        onVerticalDragEnd: (d) {
          if (_drag.value > 120 || (d.primaryVelocity ?? 0) > 700) {
            Navigator.maybePop(context);
          } else {
            _drag.animateTo(0, M3Motion.of(context).spatialDefault,
                velocity: d.primaryVelocity);
          }
        },
        child: ValueListenableBuilder<double>(
          valueListenable: _drag,
          builder: (context, drag, child) => Transform.translate(
              offset: Offset(0, drag), child: child),
          child: ColoredBox(
            color: tone.ground,
            child: CustomPaint(
              painter: decor == null
                  ? null
                  : _DecorPainter(decor.$1, decor.$2,
                      tone.accent.withValues(alpha: .15), grow),
              child: SafeArea(
                child: DefaultTextStyle(
                  style: type.baseline.bodyLarge!.copyWith(color: ink),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          label: 'Page ${_index + 1} of ${_pages.length}',
                          child: CustomPaint(
                            size: const Size(double.infinity, 4),
                            painter: _Bars(_pages.length, _index, _progress,
                                ink, rtl),
                          ),
                        ),
                        const SizedBox(height: 4),
                        // A running head: its size stops where all of it fits.
                        MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.15,
                          child: Row(
                            children: [
                              Image.asset('assets/images/mine_music_mark.png',
                                  height: 20,
                                  color: ink,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink()),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text.rich(
                                    TextSpan(children: [
                                      const TextSpan(text: 'Mine Music  '),
                                      TextSpan(
                                          text: 'Replay ${s.label}',
                                          style: TextStyle(
                                              color:
                                                  ink.withValues(alpha: .72))),
                                    ]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: type.emphasized.titleMedium!
                                        .copyWith(color: ink)),
                              ),
                              M3IconButton(
                                icon: Icons.close_rounded,
                                semanticLabel: 'Close Replay',
                                onPressed: () => Navigator.maybePop(context),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: M3Motion.pictureIn * 2,
                            // One page is gone before the next comes: words on
                            // words are not read.
                            switchInCurve: const Interval(.5, 1),
                            switchOutCurve: const Interval(.5, 1),
                            // Scaled down, never cut, on small screens.
                            child: LayoutBuilder(
                              key: ValueKey(_index),
                              builder: (context, box) => Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: SizedBox(
                                    width: box.maxWidth,
                                    child: HeldGrowth(
                                      follow: grow,
                                      builder: (context, grow) =>
                                          _body(context, page, tone, grow),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                  'Built privately from your listening on '
                                  'this device.',
                                  style: type.baseline.bodySmall!
                                      .copyWith(color: ink)),
                            ),
                            // Ways for a screen reader to turn the page.
                            Semantics(
                              button: true,
                              label: 'Previous page',
                              onTap: _previous,
                              child: const SizedBox.square(dimension: 1),
                            ),
                            Semantics(
                              button: true,
                              label: 'Next page',
                              onTap: _next,
                              child: const SizedBox.square(dimension: 1),
                            ),
                            M3IconButton(
                              icon: Icons.ios_share_rounded,
                              semanticLabel: 'Share my Replay',
                              variant: M3IconButtonVariant.filled,
                              size: M3ButtonSize.medium,
                              onPressed: _share,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, String page, _Tone tone,
      Animation<double> grow) {
    final s = widget.summary;
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final ink = tone.ink;
    String plays(int n) => n == 1 ? '1 play' : '${groupThousands(n)} plays';
    Text head(String text) => Text(text,
        style: type.emphasized.headlineLarge!.copyWith(color: ink));
    // A figure: as large as the width takes, and no larger with large text.
    Widget figure(String text, double size) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(text,
              textScaler: TextScaler.noScaling,
              style: type.emphasized.displayLarge!.copyWith(
                  color: ink, fontSize: size, height: 1.1, letterSpacing: -2)),
        );
    // A missing cover takes a colour of the page, not a dark hole.
    Widget art(String url, double size, M3Polygon shape,
            [IconData icon = Icons.music_note_rounded]) =>
        url.isEmpty
            ? _ShapedFill(
                shape: shape,
                size: size,
                color: scheme.secondaryContainer,
                on: scheme.onSecondaryContainer,
                icon: icon)
            : M3ShapedArt(
                image: m3CoverProvider(url), shape: shape, size: size);
    List<Widget> ranked(
        List<ReplayEntry> list,
        String Function(ReplayEntry) meta,
        M3Polygon first,
        M3Polygon rest,
        [IconData icon = Icons.music_note_rounded]) {
      Widget row(int i, ReplayEntry e, Color on) => Row(
            children: [
              SizedBox(
                  width: 24,
                  child: Text('${i + 1}',
                      style:
                          type.emphasized.titleMedium!.copyWith(color: on))),
              art(e.artUrl, i == 0 ? 80 : 56, i == 0 ? first : rest, icon),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: (i == 0
                                ? type.emphasized.titleLarge!
                                : type.emphasized.titleMedium!)
                            .copyWith(color: on)),
                    Text(meta(e),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!.copyWith(color: on)),
                  ],
                ),
              ),
            ],
          );
      return [
        for (final (i, e) in list.indexed)
          MergeSemantics(
            child: i == 0
                // The first has a tile of its own.
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: tone.accent,
                      borderRadius:
                          BorderRadius.circular(M3Corners.extraLarge),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: row(i, e, tone.onAccent),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: row(i, e, ink),
                  ),
          ),
      ];
    }

    const gap = SizedBox(height: 24);
    final recap = s.recap;
    final since = recap?.sinceLine;
    final letters = type.baseline.labelMedium!.copyWith(color: ink);
    final faint = ink.withValues(alpha: .24);

    final List<Widget> parts = switch (page) {
      'intro' => [
          head('Your Replay is ready.'),
          if (since != null) ...[const SizedBox(height: 8), Text(since)],
          gap,
          _CoverCluster(summary: s, grow: grow),
        ],
      'minutes' => [
          head('You listened for'),
          figure(groupThousands(s.minutes), 150),
          // Clear of the comma's tail.
          const SizedBox(height: 8),
          head('minutes'),
          gap,
          Text('${plays(s.plays)} across ${groupThousands(s.distinctSongs)} '
              '${s.distinctSongs == 1 ? 'song' : 'songs'}.'),
        ],
      'months' => [
          head(recap!.ongoing
              ? '${ReplaySummary.monthName(recap.bestMonth)} is your biggest '
                  'month so far.'
              : '${ReplaySummary.monthName(recap.bestMonth)} was your biggest '
                  'month.'),
          gap,
          MonthArc(
              recap: recap,
              grow: grow,
              color: tone.accent,
              muted: faint,
              label: letters,
              height: 220),
          gap,
          Text(
              '${groupThousands(recap.monthMs[recap.bestMonth - 1] ~/ Duration.millisecondsPerMinute)} '
              'minutes of music that month.'),
        ],
      'days' => [
          head('There was music on'),
          figure('${recap!.listeningDays} days', 80),
          gap,
          DayDots(
              recap: recap,
              grow: grow,
              color: tone.accent,
              muted: faint,
              label: letters),
          if (recap.longestStreak >= 2) ...[
            gap,
            Text('Your longest run: ${recap.longestStreak} days in a row.'),
          ],
        ],
      'personality' => [
          head('Your listening style'),
          const SizedBox(height: 32),
          Center(
            child: HabitEmblem(
              habit: recap!.personality!.habit,
              grow: grow,
              size: 220,
              plate: M3ShapeBorder(M3Shapes.cookie12Sided),
              fill: tone.accent,
              ink: tone.onAccent,
              accent: tone.detail,
            ),
          ),
          const SizedBox(height: 32),
          Text(recap.personality!.title,
              style: type.emphasized.displayMedium!.copyWith(color: ink)),
          const SizedBox(height: 12),
          Text(recap.personality!.reason),
        ],
      'song' => [
          head('Your top song'),
          gap,
          Center(
              child: art(s.topSongs.first.artUrl, 264,
                  M3Shapes.cookie12Sided)),
          gap,
          head(s.topSongs.first.title),
          const SizedBox(height: 4),
          Text('${s.topSongs.first.subtitle} · '
              '${plays(s.topSongs.first.plays)} · '
              '${formatListenTime(s.topSongs.first.ms)}'),
        ],
      'artists' => [
          head('Your top artists'),
          const SizedBox(height: 16),
          ...ranked(
              s.topArtists,
              (e) => '${formatListenTime(e.ms)} · ${plays(e.plays)}',
              M3Shapes.cookie9Sided,
              M3Shapes.circle,
              Icons.person_rounded),
        ],
      'albums' => [
          head('Your top albums'),
          const SizedBox(height: 16),
          ...ranked(
              s.topAlbums,
              (e) => '${e.subtitle} · ${formatListenTime(e.ms)}',
              M3Shapes.square,
              M3Shapes.square),
        ],
      'genres' => [
          head('You were into ${s.topGenres.first.title}.'),
          const SizedBox(height: 32),
          GenreBars(
            genres: s.topGenres,
            totalMs: s.totalMs,
            grow: grow,
            color: tone.accent,
            other: ink.withValues(alpha: .72),
            track: ink.withValues(alpha: .14),
            name: type.emphasized.titleLarge!.copyWith(color: ink),
            detail: type.baseline.bodyMedium!.copyWith(color: ink),
          ),
        ],
      'pattern' => [
          head('You listen most around'),
          const SizedBox(height: 8),
          HourRing(
            hourMs: s.hourMs,
            peak: s.peakHour!,
            grow: grow,
            color: tone.accent,
            muted: ink.withValues(alpha: .5),
            label: letters,
            centre: Text(formatHour(s.peakHour!),
                textScaler: TextScaler.noScaling,
                style: type.emphasized.displayMedium!.copyWith(color: ink)),
          ),
          const SizedBox(height: 12),
          if (s.biggestDay != null)
            Text('Your biggest day was ${s.biggestDay!.day} '
                '${ReplaySummary.monthName(s.biggestDay!.month)}, with '
                '${formatListenTime(s.biggestDayMs)} of listening.'),
          const SizedBox(height: 8),
          Text('${groupThousands(s.distinctArtists)} artists · '
              '${groupThousands(s.distinctAlbums)} albums'),
        ],
      'outro' when recap != null => [
          head("That's your ${recap.year}."),
          const SizedBox(height: 8),
          figure(groupThousands(s.minutes), 104),
          const SizedBox(height: 4),
          Text('minutes',
              style: type.emphasized.headlineSmall!.copyWith(color: ink)),
          const SizedBox(height: 16),
          _TileGrid([
            if (s.topSongs.isNotEmpty)
              (
                'Top song',
                s.topSongs.first.title,
                scheme.primary,
                scheme.onPrimary
              ),
            if (s.topArtists.isNotEmpty)
              (
                'Top artist',
                s.topArtists.first.title,
                scheme.tertiary,
                scheme.onTertiary
              ),
            (
              'Days with music',
              '${recap.listeningDays}',
              scheme.secondaryContainer,
              scheme.onSecondaryContainer
            ),
            (
              'Plays',
              groupThousands(s.plays),
              scheme.surfaceContainerHighest,
              scheme.onSurface
            ),
          ]),
          const SizedBox(height: 12),
          if (recap.ongoing) const Text('It keeps filling in as you listen.'),
          if (since != null) Text(since, style: letters),
        ],
      _ => [
          head("That's your Replay."),
          gap,
          Text('${groupThousands(s.minutes)} minutes, ${plays(s.plays)}. '
              'It keeps filling in as you listen.'),
        ],
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: parts,
    );
  }
}

/// A large shape partly off the page, per page: which, and where its middle is
/// as parts of the screen.
final Map<String, (M3Polygon, Offset)> _decor = {
  'minutes': (M3Shapes.sunny, const Offset(.98, .2)),
  'months': (M3Shapes.cookie9Sided, const Offset(.02, .86)),
  'song': (M3Shapes.flower, const Offset(1, .82)),
  'artists': (M3Shapes.puffy, const Offset(.92, .84)),
  'albums': (M3Shapes.cookie4Sided, const Offset(.06, .84)),
  'genres': (M3Shapes.clover4Leaf, const Offset(.96, .18)),
  'days': (M3Shapes.softBurst, const Offset(.98, .84)),
  'pattern': (M3Shapes.cookie6Sided, const Offset(.02, .1)),
  'personality': (M3Shapes.clover8Leaf, const Offset(1, .86)),
};

/// The colours of a page: its ground, the words on it, and the strong colour
/// its chart or first row is drawn in, with what goes on that.
class _Tone {
  const _Tone(
      this.ground, this.ink, this.accent, this.onAccent, this.detail);

  final Color ground;
  final Color ink;
  final Color accent;
  final Color onAccent;

  /// A second colour on [accent].
  final Color detail;

  /// Three grounds in turn, apart in hue and in depth.
  static _Tone of(ColorScheme c, int page) => switch (page % 3) {
        0 => _Tone(c.primaryContainer, c.onPrimaryContainer, c.tertiary,
            c.onTertiary, c.tertiaryContainer),
        1 => _Tone(c.tertiaryContainer, c.onTertiaryContainer, c.primary,
            c.onPrimary, c.primaryContainer),
        // The quiet one lies nearer the plain surface.
        _ => _Tone(
            Color.alphaBlend(
                c.secondaryContainer.withValues(alpha: .45), c.surface),
            c.onSurface,
            c.primary,
            c.onPrimary,
            c.primaryContainer),
      };
}

class _DecorPainter extends CustomPainter {
  _DecorPainter(this.shape, this.at, this.color, this.grow)
      : super(repaint: grow);

  final M3Polygon shape;
  final Offset at;
  final Color color;
  final Animation<double> grow;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width * .82;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width * at.dx, size.height * at.dy);
    canvas.rotate((grow.value - 1) * .5);
    canvas.drawPath(
        M3ShapeBorder(shape).getOuterPath(
            Rect.fromCircle(center: Offset.zero, radius: side / 2)),
        Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DecorPainter old) =>
      old.shape != shape || old.at != at || old.color != color;
}

/// The year's covers, each in a shape of its own; where there are too few, the
/// shape is filled with a colour of the scheme.
class _CoverCluster extends StatelessWidget {
  const _CoverCluster({required this.summary, required this.grow});

  final ReplaySummary summary;
  final Animation<double> grow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = summary;
    final urls = <String>{
      for (final e in [
        ...s.topSongs.take(1),
        ...s.topAlbums.take(1),
        ...s.topArtists.take(3),
        ...s.topAlbums,
        ...s.topSongs,
      ])
        if (e.artUrl.isNotEmpty) e.artUrl,
    }.toList();
    // Middle of each and its width, as parts of the box; the first on top.
    final spots = <(double, double, double, M3Polygon, Color, Color)>[
      (.50, .50, .58, M3Shapes.cookie12Sided, scheme.primary,
          scheme.onPrimary),
      (.17, .17, .34, M3Shapes.circle, scheme.tertiary, scheme.onTertiary),
      (.83, .19, .33, M3Shapes.clover4Leaf, scheme.secondary,
          scheme.onSecondary),
      (.18, .82, .34, M3Shapes.square, scheme.secondary, scheme.onSecondary),
      (.82, .81, .36, M3Shapes.cookie4Sided, scheme.tertiary,
          scheme.onTertiary),
    ];
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, box) {
          final side = box.maxWidth;
          Widget piece(int i) {
            final (x, y, f, shape, fill, on) = spots[i];
            final size = side * f;
            return Positioned(
              left: x * side - size / 2,
              top: y * side - size / 2,
              child: AnimatedBuilder(
                animation: grow,
                builder: (context, child) {
                  // One after another, from the middle.
                  final t = ((grow.value - i * .06) / .7).clamp(0.0, 1.0);
                  return Transform.rotate(
                    angle: (1 - t) * (i.isEven ? -.5 : .5),
                    child:
                        Transform.scale(scale: .6 + .4 * t, child: child),
                  );
                },
                child: i < urls.length
                    ? M3ShapedArt(
                        image: m3CoverProvider(urls[i]),
                        shape: shape,
                        size: size)
                    : _ShapedFill(
                        shape: shape,
                        size: size,
                        color: fill,
                        on: on,
                        icon: Icons.music_note_rounded),
              ),
            );
          }

          return SizedBox.square(
            dimension: side,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = spots.length - 1; i >= 0; i--) piece(i),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A shape in one colour with a glyph, where there is no picture.
class _ShapedFill extends StatelessWidget {
  const _ShapedFill({
    required this.shape,
    required this.size,
    required this.color,
    required this.on,
    required this.icon,
  });

  final M3Polygon shape;
  final double size;
  final Color color;
  final Color on;
  final IconData icon;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration:
                ShapeDecoration(color: color, shape: M3ShapeBorder(shape)),
            child: Icon(icon, size: size * .36, color: on),
          ),
        ),
      );
}

/// Tonal tiles two by two; a lone last one takes the row.
class _TileGrid extends StatelessWidget {
  const _TileGrid(this.tiles);

  /// Name, value, ground and words.
  final List<(String, String, Color, Color)> tiles;

  @override
  Widget build(BuildContext context) {
    final type = M3Type.of(context);
    Widget tile((String, String, Color, Color) t, double width) {
      final (label, value, ground, on) = t;
      return Expanded(
        child: MergeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: ground,
              borderRadius: BorderRadius.circular(M3Corners.extraLarge),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(label,
                      style: type.baseline.labelLarge!.copyWith(color: on)),
                  const SizedBox(height: 8),
                  Text(value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: wholeWords(
                          context,
                          value,
                          type.emphasized.titleLarge!.copyWith(color: on),
                          width - 2 * 16)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final half = (box.maxWidth - 8) / 2;
      return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tiles.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tile(tiles[i], i + 1 < tiles.length ? half : box.maxWidth),
                if (i + 1 < tiles.length) ...[
                  const SizedBox(width: 8),
                  tile(tiles[i + 1], half),
                ],
              ],
            ),
          ),
        ],
      ],
      );
    });
  }
}

class _Bars extends CustomPainter {
  _Bars(this.count, this.index, this.progress, this.color, this.rtl)
      : super(repaint: progress);

  final int count;
  final int index;
  final Animation<double> progress;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final width = (size.width - 4 * (count - 1)) / count;
    for (var i = 0; i < count; i++) {
      var x = i * (width + 4);
      if (rtl) x = size.width - x - width;
      final full = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 0, width, size.height), const Radius.circular(2));
      canvas.drawRRect(full, Paint()..color = color.withValues(alpha: 0.3));
      final value = i < index ? 1.0 : (i == index ? progress.value : 0.0);
      if (value > 0) {
        final done = width * value;
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(rtl ? x + width - done : x, 0, done, size.height),
                const Radius.circular(2)),
            Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.index != index || old.color != color || old.count != count;
}
