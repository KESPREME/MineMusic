// lib/widgets/settings/settings_scaffold.dart
//
// Every Settings page: a large title that shrinks into a compact bar as the
// page scrolls, a way out, and one short rise as it opens.
//
// The collapse is driven by the scroll offset and only paints and transforms:
// the title is laid out once and flown, the bar is a painted rectangle, and
// nothing in the list is relaid because the header changed.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import '../../theme/app_font.dart';
import '../jelly_icon_button.dart';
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
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: canvas,
        body: Stack(
          children: [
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
                            widget.pinned!, widget.pinnedHeight, canvas),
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

class _Pinned extends SliverPersistentHeaderDelegate {
  _Pinned(this.child, this.height, this.canvas);

  final Widget child;
  final double height;
  final Color canvas;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      ColoredBox(color: canvas, child: SizedBox.expand(child: child));

  @override
  bool shouldRebuild(_Pinned old) =>
      old.child != child || old.height != height || old.canvas != canvas;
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

/// The bar's ground: it shrinks with the offset, and gets a hairline once
/// content is passing under it.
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
    final height = top + math.max(_barHeight, expanded - offset);
    c.drawRect(Rect.fromLTWH(0, 0, size.width, height),
        Paint()..color = canvas.withValues(alpha: 0.96));
    final under = ((offset - (expanded - _barHeight)) / 12).clamp(0.0, 1.0);
    if (under > 0) {
      c.drawRect(Rect.fromLTWH(0, height - 1, size.width, 1),
          Paint()..color = Colors.white.withValues(alpha: 0.1 * under));
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.top != top || old.expanded != expanded || old.canvas != canvas;
}
