// Replay told one fact per page. The progress controller is the only clock; it
// stops while a finger holds the page, and nothing else ticks. With the phone's
// animations off the pages are still pictures that cross-fade.

import 'package:flutter/material.dart';

import '../../../design/tokens/motion.dart';
import '../../../presentation/replay/without_mini_player.dart';
import '../../../screens/replay_story_screen.dart' show ReplayStoryScreen;
import '../../../services/replay/replay_summary.dart';
import '../../../widgets/replay/recap_charts.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_shaped_art.dart';
import '../../motion/m3_spring.dart';
import '../../player/m3_mini_host.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart';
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
    final (fill, ink) = switch (_index % 3) {
      0 => (scheme.primaryContainer, scheme.onPrimaryContainer),
      1 => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      _ => (scheme.secondaryContainer, scheme.onSecondaryContainer),
    };
    final s = widget.summary;
    final rtl = Directionality.of(context) == TextDirection.rtl;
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
            color: fill,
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
                      Row(
                        children: [
                          Expanded(
                            child: Text('Replay ${s.label}',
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
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: M3Motion.pictureIn * 2,
                          // Scaled down, never cut, on small screens.
                          child: LayoutBuilder(
                            key: ValueKey(_index),
                            builder: (context, box) => Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(
                                  width: box.maxWidth,
                                  child: _body(context, page, ink),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                                'Built privately from your listening on this '
                                'device.',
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
    );
  }

  Widget _body(BuildContext context, String page, Color ink) {
    final s = widget.summary;
    final type = M3Type.of(context);
    String plays(int n) => n == 1 ? '1 play' : '${groupThousands(n)} plays';
    Text head(String text) => Text(text,
        style: type.emphasized.headlineMedium!.copyWith(color: ink));
    Text big(String text) =>
        Text(text, style: type.emphasized.displayLarge!.copyWith(color: ink));
    Widget art(String url, double size, {bool circle = false}) => M3ShapedArt(
          image: m3CoverProvider(url),
          shape: circle ? M3Shapes.circle : M3Shapes.square,
          size: size,
        );
    List<Widget> ranked(List<ReplayEntry> list, String Function(ReplayEntry) meta,
            {bool circle = false}) =>
        [
          for (final (i, e) in list.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(width: 24, child: Text('${i + 1}')),
                  art(e.artUrl, i == 0 ? 72 : 56, circle: circle),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('${e.title}\n${meta(e)}',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
        ];
    const gap = SizedBox(height: 24);
    final recap = s.recap;
    final since = recap?.sinceLine;
    final grow = M3Motion.of(context).reduced
        ? kAlwaysCompleteAnimation
        : _grow;
    final letters = type.baseline.labelMedium!.copyWith(color: ink);
    final faint = ink.withValues(alpha: .22);

    final List<Widget> parts = switch (page) {
      'intro' => [
          head('Your Replay is ready.'),
          if (since != null) ...[const SizedBox(height: 8), Text(since)],
          gap,
          if (s.topSongs.isNotEmpty)
            Center(child: art(s.topSongs.first.artUrl, 224)),
        ],
      'minutes' => [
          head('You listened for'),
          big(groupThousands(s.minutes)),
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
              color: ink,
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
          big('${recap!.listeningDays} days'),
          gap,
          DayDots(
              recap: recap,
              grow: grow,
              color: ink,
              muted: faint,
              label: letters),
          if (recap.longestStreak >= 2) ...[
            gap,
            Text('Your longest run: ${recap.longestStreak} days in a row.'),
          ],
        ],
      'personality' => [
          head('Your listening style'),
          gap,
          big(recap!.personality!.title),
          gap,
          Text(recap.personality!.reason),
        ],
      'song' => [
          head('Your top song'),
          gap,
          Center(child: art(s.topSongs.first.artUrl, 224)),
          gap,
          head(s.topSongs.first.title),
          Text('${s.topSongs.first.subtitle} · '
              '${plays(s.topSongs.first.plays)} · '
              '${formatListenTime(s.topSongs.first.ms)}'),
        ],
      'artists' => [
          head('Your top artists'),
          gap,
          ...ranked(s.topArtists,
              (e) => '${formatListenTime(e.ms)} · ${plays(e.plays)}',
              circle: true),
        ],
      'albums' => [
          head('Your top albums'),
          gap,
          ...ranked(
              s.topAlbums, (e) => '${e.subtitle} · ${formatListenTime(e.ms)}'),
        ],
      'genres' => [
          head('You were into ${s.topGenres.first.title}.'),
          gap,
          for (final (i, g) in s.topGenres.indexed)
            Text('${i + 1}  ${g.title}  ·  ${formatListenTime(g.ms)}'),
        ],
      'pattern' => [
          head('You listen most around'),
          big(formatHour(s.peakHour!)),
          gap,
          if (s.biggestDay != null)
            Text('Your biggest day was ${s.biggestDay!.day} '
                '${ReplaySummary.monthName(s.biggestDay!.month)}, with '
                '${formatListenTime(s.biggestDayMs)} of listening.'),
          Text('${groupThousands(s.distinctArtists)} artists · '
              '${groupThousands(s.distinctAlbums)} albums'),
        ],
      'outro' when recap != null => [
          head("That's your ${recap.year}."),
          const SizedBox(height: 12),
          big(groupThousands(s.minutes)),
          const Text('minutes'),
          const SizedBox(height: 16),
          for (final (label, value) in [
            if (s.topSongs.isNotEmpty) ('Top song', s.topSongs.first.title),
            if (s.topArtists.isNotEmpty)
              ('Top artist', s.topArtists.first.title),
            ('Days with music', '${recap.listeningDays}'),
            ('Plays', groupThousands(s.plays)),
          ])
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: letters),
                    Text(value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            type.emphasized.titleLarge!.copyWith(color: ink)),
                  ],
                ),
              ),
            ),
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
