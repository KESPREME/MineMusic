// lib/widgets/settings/settings_scaffold.dart
//
// Every Settings page: a large title that shrinks into a compact bar as the
// page scrolls, a way out, and one short rise as it opens.
//
// The collapse is driven by the scroll offset and only paints and transforms:
// the title is laid out once and flown, the bar is a painted rectangle, and
// nothing in the list is relaid because the header changed. Behind it all is
// the accent's glow, painted once.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import '../../design/tokens/system_ui.dart';
import '../../theme/amoled_theme.dart';
import '../../theme/app_font.dart';
import '../jelly_icon_button.dart';
import 'glass_card.dart';
import 'settings_style.dart';

const double _barHeight = 56;

class SettingsPageScaffold extends StatefulWidget {
  const SettingsPageScaffold({
    super.key,
    required this.title,
    required this.children,
    this.root = false,
    this.pinned,
    this.pinnedHeight = 0,
  });

  final String title;
  final List<Widget> children;

  /// The first page: close on the right, the large title on the bar's own row.
  final bool root;

  /// Stays under the bar while the rest scrolls (the Appearance preview).
  final Widget? pinned;
  final double pinnedHeight;

  @override
  State<SettingsPageScaffold> createState() => _SettingsPageScaffoldState();
}

class _SettingsPageScaffoldState extends State<SettingsPageScaffold>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  late final AnimationController _intro =
      AnimationController(vsync: this, duration: Motion.entrance);
  bool _entered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entered) return;
    _entered = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _intro.value = 1;
    } else {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The first six blocks come up one after another; spacers do not count.
  List<Widget> _staggered() {
    var n = 0;
    return [
      for (final child in widget.children)
        if (child is SizedBox)
          child
        else
          _Rise(
            key: child.key == null ? null : ValueKey<Key>(child.key!),
            intro: _intro,
            step: math.min(n++, 5),
            child: child,
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final canvas = SettingsStyle.canvas(context);
    final top = MediaQuery.paddingOf(context).top;
    final bottom = math.max(120.0, MediaQuery.paddingOf(context).bottom + 96);
    final expanded = widget.root ? 96.0 : 112.0;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kSystemUiStyle,
      child: Scaffold(
        backgroundColor: canvas,
        body: Stack(
          children: [
            // Always in the tree, glow or not: taking it out would shift the
            // children below and rebuild the scroll view.
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _WashPainter(AmoledTheme.isOn(context)
                      ? null
                      : Theme.of(context).colorScheme.primary),
                ),
              ),
            ),
            Positioned.fill(
              top: top + _barHeight,
              child: SafeArea(
                top: false,
                bottom: false,
                child: CustomScrollView(
                  controller: _scroll,
                  // Clamping: no stretch glow, no rubber band under the bar.
                  physics: const ClampingScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverToBoxAdapter(
                        child: SizedBox(height: expanded - _barHeight)),
                    if (widget.pinned != null)
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _Pinned(
                          child: widget.pinned!,
                          height: widget.pinnedHeight,
                          ground: _Ground(
                            scroll: _scroll,
                            canvas: canvas,
                            accent: AmoledTheme.isOn(context)
                                ? null
                                : Theme.of(context).colorScheme.primary,
                            screen: MediaQuery.sizeOf(context),
                            top: top + _barHeight,
                            spacer: expanded - _barHeight,
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _staggered(),
                      ),
                    ),
                    SliverPadding(padding: EdgeInsets.only(bottom: bottom)),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: top + expanded,
              child: _CollapsingHeader(
                scroll: _scroll,
                title: widget.title,
                root: widget.root,
                top: top,
                expanded: expanded,
                canvas: canvas,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Transform only, and it stays in the tree at rest, so nothing below it is
/// remounted when the entrance ends.
class _Rise extends StatelessWidget {
  const _Rise({
    super.key,
    required this.intro,
    required this.step,
    required this.child,
  });

  final Animation<double> intro;
  final int step;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = step * 0.1;
    return AnimatedBuilder(
      animation: intro,
      builder: (context, child) {
        final t = Motion.enter
            .transform(((intro.value - start) / (1 - start)).clamp(0.0, 1.0));
        return Transform.translate(
            offset: Offset(0, 22.0 * (1 - t)), child: child);
      },
      child: child,
    );
  }
}

class _WashPainter extends CustomPainter {
  _WashPainter(this.accent);

  /// Null in pure black.
  final Color? accent;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = accent;
    if (glow != null) SettingsWash.paint(canvas, size, glow);
  }

  @override
  bool shouldRepaint(_WashPainter old) => old.accent != accent;
}

/// The ground under a pinned picture: the same canvas and glow as the page
/// behind it, so rows pass under it unseen, and a short fade below so they
/// leave softly instead of being cut.
class _Ground extends CustomPainter {
  _Ground({
    required this.scroll,
    required this.canvas,
    required this.accent,
    required this.screen,
    required this.top,
    required this.spacer,
  }) : super(repaint: scroll);

  final ScrollController scroll;
  final Color canvas;

  /// Null in pure black, where there is no glow.
  final Color? accent;
  final Size screen;

  /// Where the scroll view starts, and how far down it the picture rests.
  final double top;
  final double spacer;

  static const double fade = 24;

  @override
  void paint(Canvas c, Size size) {
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    // This box's place on the screen.
    final y = top + math.max(0.0, spacer - offset);
    final glow = accent;
    c.save();
    c.clipRect(Offset.zero & size);
    c.drawRect(Offset.zero & size, Paint()..color = canvas);
    if (glow != null) {
      c.translate(0, -y);
      SettingsWash.paint(c, screen, glow);
    }
    c.restore();

    final under = ((offset - spacer) / fade).clamp(0.0, 1.0);
    if (under <= 0) return;
    final edge = glow == null
        ? canvas
        : Color.alphaBlend(
            glow.withValues(
                alpha: SettingsWash.alphaAt(y + size.height, screen)),
            canvas);
    final rect = Rect.fromLTWH(0, size.height, size.width, fade);
    c.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            edge.withValues(alpha: under),
            edge.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_Ground old) =>
      old.canvas != canvas ||
      old.accent != accent ||
      old.screen != screen ||
      old.top != top ||
      old.spacer != spacer;
}

class _Pinned extends SliverPersistentHeaderDelegate {
  _Pinned({required this.child, required this.height, required this.ground});

  final Widget child;
  final double height;
  final _Ground ground;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      CustomPaint(painter: ground, child: SizedBox.expand(child: child));

  @override
  bool shouldRebuild(_Pinned old) =>
      old.child != child ||
      old.height != height ||
      old.ground.shouldRepaint(ground);
}

class _CollapsingHeader extends StatelessWidget {
  const _CollapsingHeader({
    required this.scroll,
    required this.title,
    required this.root,
    required this.top,
    required this.expanded,
    required this.canvas,
  });

  final ScrollController scroll;
  final String title;
  final bool root;
  final double top;
  final double expanded;
  final Color canvas;

  double get _offset => scroll.hasClients ? scroll.offset : 0;

  @override
  Widget build(BuildContext context) {
    // Merged here so the measurement below and the Text agree on every field.
    final style = DefaultTextStyle.of(context).style.merge(AppFont.style(
          color: Colors.white,
          fontSize: 34,
          fontWeight: FontWeight.w800,
          letterSpacing: -1,
          height: 1.15,
        ));
    // A bar title grows a little with the system text size, not without bound.
    final grow = (MediaQuery.textScalerOf(context).scale(34) / 34)
        .clamp(1.0, 1.25)
        .toDouble();
    final distance = expanded - _barHeight;
    // Where the title and the button sit, from the status bar down.
    final largeY = root ? 56.0 : 80.0;
    final buttonY = root ? 56.0 : _barHeight / 2;
    const smallY = _barHeight / 2;

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final measure = TextPainter(
          text: TextSpan(text: title, style: style),
          textDirection: Directionality.of(context),
          maxLines: 1,
        )..layout();
        final w = measure.width;
        final h = measure.height;
        measure.dispose();
        final large = math.min(grow, (width - 40 - (root ? 56 : 0)) / w);
        final small = math.min(17 * grow / 34, (width - 128) / w);

        double t() => (_offset / distance).clamp(0.0, 1.0).toDouble();

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _BarPainter(
                    scroll: scroll,
                    top: top,
                    expanded: expanded,
                    canvas: canvas,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              width: w.ceilToDouble() + 1,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: scroll,
                  builder: (context, child) {
                    final v = t();
                    final s = large + (small - large) * v;
                    final x = 20 + ((width - w * small) / 2 - 20) * v;
                    final y = top + largeY + (smallY - largeY) * v - h * s / 2;
                    return Transform(
                      transform: Matrix4.identity()
                        ..translateByDouble(x, y, 0, 1)
                        ..scaleByDouble(s, s, 1, 1),
                      child: child,
                    );
                  },
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      softWrap: false,
                      textScaler: TextScaler.noScaling,
                      style: style,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: root ? null : 8,
              right: root ? 12 : null,
              top: top - 24,
              width: 48,
              height: 48,
              child: AnimatedBuilder(
                animation: scroll,
                builder: (context, child) => Transform.translate(
                  offset: Offset(0, buttonY + (smallY - buttonY) * t()),
                  child: child,
                ),
                child: JellyIconButton(
                  tooltip: root ? 'Close' : 'Back',
                  onPressed: () => Navigator.maybePop(context),
                  icon: Icon(
                    root
                        ? Icons.close_rounded
                        : Icons.arrow_back_ios_new_rounded,
                    size: root ? 24 : 20,
                    color: SettingsStyle.icon,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Once content is passing under the collapsed bar, it takes a tint and a
/// hairline. At rest it paints nothing, so the glow reaches the top.
class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.scroll,
    required this.top,
    required this.expanded,
    required this.canvas,
  }) : super(repaint: scroll);

  final ScrollController scroll;
  final double top;
  final double expanded;
  final Color canvas;

  @override
  void paint(Canvas c, Size size) {
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    final under = ((offset - (expanded - _barHeight)) / 12).clamp(0.0, 1.0);
    if (under <= 0) return;
    final height = top + _barHeight;
    c.drawRect(Rect.fromLTWH(0, 0, size.width, height),
        Paint()..color = canvas.withValues(alpha: 0.82 * under));
    c.drawRect(Rect.fromLTWH(0, height - 1, size.width, 1),
        Paint()..color = Colors.white.withValues(alpha: 0.1 * under));
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.top != top || old.expanded != expanded || old.canvas != canvas;
}
