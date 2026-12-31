import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tokens/m3_type.dart';

/// A large flexible app bar, as a sliver: the title starts big below the bar,
/// on one or two lines, and scrolls up into a small one.
///
/// Only the big title's transform and the two opacities follow the scroll.
class M3AppBar extends StatefulWidget {
  const M3AppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
  });

  static const Key surfaceKey = ValueKey('m3-app-bar');
  static const Key largeKey = ValueKey('m3-app-bar-large');
  static const Key smallKey = ValueKey('m3-app-bar-small');

  final String title;
  final String? subtitle;

  /// A back button by itself on a page that can be left.
  final Widget? leading;
  final List<Widget> actions;

  @override
  State<M3AppBar> createState() => _M3AppBarState();
}

class _M3AppBarState extends State<M3AppBar> {
  /// The big title's height and what it was measured for: the builder below
  /// runs on every scroll frame, the text need not.
  (Object, double)? _measured;

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final subtitle = widget.subtitle;
    final colors = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final large =
        type.emphasized.headlineLarge!.copyWith(color: colors.onSurface);
    final under =
        type.baseline.titleMedium!.copyWith(color: colors.onSurfaceVariant);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final back = widget.leading ??
        (ModalRoute.of(context)?.impliesAppBarDismissal ?? false
            ? const BackButton()
            : null);

    return SliverLayoutBuilder(builder: (context, constraints) {
      double height(String text, TextStyle style, int lines) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textScaler: scaler,
          textDirection: direction,
          maxLines: lines,
        )..layout(
            maxWidth: math.max(0, constraints.crossAxisExtent - 2 * _Bar.side));
        final result = painter.height;
        painter.dispose();
        return result;
      }

      final asked = (
        constraints.crossAxisExtent,
        title,
        subtitle,
        scaler,
        large,
        under,
        direction,
      );
      if (_measured?.$1 != asked) {
        _measured = (
          asked,
          (height(title, large, 2) +
                  (subtitle == null
                      ? 0
                      : height(subtitle, under, 2) + _Bar.gap) +
                  _Bar.below)
              .ceilToDouble(),
        );
      }
      return SliverPersistentHeader(
        pinned: true,
        delegate: _Bar(
          title: title,
          subtitle: subtitle,
          leading: back,
          actions: widget.actions,
          large: large,
          small: type.emphasized.titleLarge!.copyWith(color: colors.onSurface),
          under: under,
          rest: colors.surface,
          scrolled: colors.surfaceContainer,
          top: top,
          block: _measured!.$2,
        ),
      );
    });
  }
}

class _Bar extends SliverPersistentHeaderDelegate {
  _Bar({
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.actions,
    required this.large,
    required this.small,
    required this.under,
    required this.rest,
    required this.scrolled,
    required this.top,
    required this.block,
  });

  static const double height = 64;
  static const double side = 16;
  static const double below = 20;

  /// Between the title and the subtitle.
  static const double gap = 4;

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final TextStyle large;
  final TextStyle small;
  final TextStyle under;
  final Color rest;
  final Color scrolled;
  final double top;

  /// The room the big title takes, which is what scrolls away.
  final double block;

  @override
  double get minExtent => top + height;

  @override
  double get maxExtent => minExtent + block;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final gone = (shrinkOffset / block).clamp(0.0, 1.0);
    final collapsed = gone >= 0.75;
    return Material(
      key: M3AppBar.surfaceKey,
      color: Color.lerp(rest, scrolled, gone),
      child: Stack(
        children: [
          // Under the bar, so that it scrolls in behind it.
          PositionedDirectional(
            top: minExtent,
            start: 0,
            end: 0,
            bottom: 0,
            child: ClipRect(
              child: OverflowBox(
                minHeight: block,
                maxHeight: block,
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(side, 0, side, below),
                  child: Align(
                    alignment: AlignmentDirectional.bottomStart,
                    child: Transform.scale(
                      scale: 1 - 0.15 * gone,
                      alignment: AlignmentDirectional.bottomStart
                          .resolve(Directionality.of(context)),
                      child: Opacity(
                        opacity: (1 - gone * 4 / 3).clamp(0.0, 1.0),
                        child: ExcludeSemantics(
                          excluding: collapsed,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  key: M3AppBar.largeKey,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: large,
                                ),
                              ),
                              if (subtitle != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: _Bar.gap),
                                  child: Text(
                                    subtitle!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: under,
                                  ),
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
          ),
          Positioned(
            top: top,
            left: 4,
            right: 4,
            height: height,
            child: Row(
              children: [
                if (leading != null) leading!,
                Expanded(
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                        start: leading == null ? side - 4 : 4, end: 4),
                    child: Opacity(
                      opacity: ((gone - 0.5) * 2).clamp(0.0, 1.0),
                      child: ExcludeSemantics(
                        excluding: !collapsed,
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            key: M3AppBar.smallKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: small,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Built from the page's own widgets, so anything may have changed.
  @override
  bool shouldRebuild(_Bar oldDelegate) => true;
}
