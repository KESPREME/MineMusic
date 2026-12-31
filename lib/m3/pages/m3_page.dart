import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../widgets/build_ahead.dart';
import '../components/m3_app_bar.dart';
import '../components/m3_buttons.dart';
import '../components/m3_pull_refresh.dart';
import '../player/m3_mini_host.dart';
import '../tokens/m3_type.dart';
import 'm3_foot_fade.dart';

/// Space at the sides of a page.
const double kM3PageSide = 16;

/// A page of the app: a large title that scrolls into a small one, then
/// [slivers], clear of the mini player and the nav bar at the end.
class M3Page extends StatelessWidget {
  const M3Page({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
    required this.slivers,
    this.controller,
    this.onRefresh,
    this.fadeUnderMini = false,
    this.buildAhead = false,
  });

  final String title;
  final String? subtitle;

  /// A back button by itself on a page that can be left.
  final Widget? leading;
  final List<Widget> actions;
  final List<Widget> slivers;
  final ScrollController? controller;
  final Future<void> Function()? onRefresh;

  /// Rows fade out before they run under the mini player, not only under the
  /// system's buttons.
  final bool fadeUnderMini;

  /// The page is long, of [KeptShelf]s in a [ShelfCount]: they are built before
  /// they are scrolled to.
  final bool buildAhead;

  @override
  Widget build(BuildContext context) {
    final all = [
      M3AppBar(
        title: title,
        subtitle: subtitle,
        leading: leading,
        actions: actions,
      ),
      ...slivers,
      const M3PageEnd(),
    ];
    Widget scroll([ScrollCacheExtent? reach]) => CustomScrollView(
          controller: controller,
          // A short page can still be pulled.
          physics:
              onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
          scrollCacheExtent: reach,
          slivers: all,
        );
    final list = buildAhead
        ? BuildAhead(builder: (context, reach) => scroll(reach))
        : scroll();
    return M3ClearOfMini(
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        resizeToAvoidBottomInset: false,
        body: M3FootFade(
          underMini: fadeUnderMini,
          child: onRefresh == null
              ? list
              : M3PullRefresh(onRefresh: onRefresh!, child: list),
        ),
      ),
    );
  }
}

/// The last sliver of a page: what the mini player and the nav bar cover.
class M3PageEnd extends StatelessWidget {
  const M3PageEnd({super.key});

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
      child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 16));
}

/// Names what follows on a page, with an optional way to all of it.
class M3SectionHeading extends StatelessWidget {
  const M3SectionHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.actionLabel = 'Show all',
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(kM3PageSide, 24, 4, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: type.emphasized.titleLarge!
                          .copyWith(color: scheme.onSurface),
                    ),
                    if (subtitle case final line?)
                      Text(
                        line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
            if (onAction != null)
              M3Button(
                label: actionLabel,
                variant: M3ButtonVariant.text,
                onPressed: onAction,
              ),
          ],
        ),
      ),
    );
  }
}
