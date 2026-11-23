import 'package:flutter/material.dart';

/// The tab pages, switched instantly (Apple Music does the same).
///
/// Tabs are the most frequent control in the app, so they do not animate: the
/// tab bar's indicator already says where you went, and any duration reads as
/// delay. The class keeps the name it had when it cross-faded, so callers do
/// not change; it no longer fades, and a fade over the pages was a layer over
/// glass anyway.
///
/// IndexedStack keeps every tab alive (state + scroll positions). Crucially
/// there is NO horizontal swipe gesture - so horizontal drag owners inside
/// pages (swipe deck) never fight a PageView in the gesture arena.
class FadeIndexedStack extends StatelessWidget {
  const FadeIndexedStack({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      IndexedStack(index: index, children: children);
}
