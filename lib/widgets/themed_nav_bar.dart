import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'liquid_glass_nav_bar.dart';

/// The navigation bar of the glass shell: a continuous liquid-glass platter
/// with a minimizable dock on scroll and a morphing search pill. Material You
/// has a shell of its own (`lib/m3`).
class ThemedNavBar extends StatelessWidget {
  final int currentIndex;
  final Function(int) onTap;
  final List<BottomNavigationBarItem> items;

  final bool searchMode;
  final bool searchLit;
  final ValueChanged<bool>? onSearchToggle;
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final ValueChanged<String>? onSearchSubmitted;
  final VoidCallback? onSearchCancel;

  final lgw.GlassTabBarMinimizeController? minimizeController;
  final VoidCallback? onMinimizedTabTap;
  final VoidCallback? onExpandPlayer;

  const ThemedNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
    this.searchMode = false,
    this.searchLit = false,
    this.onSearchToggle,
    this.searchController,
    this.searchFocusNode,
    this.onSearchSubmitted,
    this.onSearchCancel,
    this.minimizeController,
    this.onMinimizedTabTap,
    this.onExpandPlayer,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidGlassNavBar(
      currentIndex: currentIndex,
      onTap: onTap,
      items: items,
      searchMode: searchMode,
      searchLit: searchLit,
      minimizeController: minimizeController,
      onMinimizedTabTap: onMinimizedTabTap,
      onExpandPlayer: onExpandPlayer,
      onSearchToggle: onSearchToggle,
      searchController: searchController,
      searchFocusNode: searchFocusNode,
      onSearchSubmitted: onSearchSubmitted,
      onSearchCancel: onSearchCancel,
    );
  }
}
