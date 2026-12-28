import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/app_font.dart';
import 'jelly_icon_button.dart';

/// A pinned page header: a large title on the page margin that settles beside
/// the back button as the list scrolls under a painted fade.
class LargeTitleAppBar extends StatelessWidget {
  const LargeTitleAppBar({super.key, required this.title});

  final String title;

  static const double expanded = 120;

  /// The page margin the large title sits on.
  static const double margin = 16;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return SliverAppBar(
      surfaceTintColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      pinned: true,
      expandedHeight: expanded,
      leading: Container(
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.3),
          shape: BoxShape.circle,
        ),
        child: JellyIconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          tooltip: 'Back',
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          // 1 expanded, 0 collapsed.
          final open = ((constraints.maxHeight - top - kToolbarHeight) /
                  (expanded - kToolbarHeight))
              .clamp(0.0, 1.0);
          final closed = 1 - open;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.95 * closed),
                  Colors.black.withValues(alpha: 0.90 * closed),
                  Colors.black.withValues(alpha: 0),
                ],
                stops: const [0, 0.78, 1],
              ),
            ),
            child: FlexibleSpaceBar(
              centerTitle: false,
              expandedTitleScale: 1,
              titlePadding: EdgeInsets.only(
                left: lerpDouble(56, margin, open)!,
                bottom: 14,
                right: margin,
              ),
              title: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppFont.style(
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  fontSize: 20 + 8 * open,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
