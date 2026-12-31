import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';

import '../design/glass/chrome_glass.dart';
import '../design/tokens/motion.dart';
import '../design/tokens/type.dart' as type_tokens;
import '../models/track.dart';
import '../providers/mini_player_visibility.dart';
import '../providers/music_provider.dart';
import '../utils/color_utils.dart';
import 'mini_player.dart';

/// Continuous liquid-glass navigation platter (liquid_glass_widgets
/// [lgw.GlassTabBar.minimizable] / [lgw.GlassTabBar.searchable]).
///
/// One glass surface hosts all tabs; the selected item is a physical
/// magic-lens indicator that springs between tabs. On scroll down, the bar
/// minimizes into a single active tab circle on the left and standalone search
/// button on the right, while the [MiniPlayer] accessory smoothly animates down
/// and docks into the baseline gap between them.
class LiquidGlassNavBar extends StatelessWidget {
  const LiquidGlassNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
    required this.searchMode,
    this.searchLit = false,
    this.minimizeController,
    this.onMinimizedTabTap,
    this.onExpandPlayer,
    this.onSearchToggle,
    this.searchController,
    this.searchFocusNode,
    this.onSearchSubmitted,
    this.onSearchCancel,
  });

  final int currentIndex;
  final Function(int) onTap;
  final List<BottomNavigationBarItem> items;

  final bool searchMode;

  /// Search is open behind the page on screen: its button is lit, no tab is.
  final bool searchLit;
  final lgw.GlassTabBarMinimizeController? minimizeController;
  final VoidCallback? onMinimizedTabTap;
  final VoidCallback? onExpandPlayer;
  final ValueChanged<bool>? onSearchToggle;
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final ValueChanged<String>? onSearchSubmitted;
  final VoidCallback? onSearchCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Refraction by default; dark frosted glass on pure black (see
    // chrome_glass.dart for why). Read once per build, not per frame.
    final spec = ChromeGlassSpec.of(context);

    // Only the three things this bar shows. A full listen rebuilt the most
    // expensive widget in the app (glass, refraction, the tab bar and the pill)
    // on every provider notification - downloads, search, lyrics, the feed.
    final mini = MiniPlayerVisibility.instance;
    ({PaletteGenerator? palette, bool shows, Track? away})? state;
    try {
      mini.follow(context.read<MusicProvider>());
      state = context.select<MusicProvider, ({PaletteGenerator? palette, bool shows, Track? away})>(
        (p) => (
          palette: p.paletteGenerator,
          shows: mini.shows(p),
          // The song the Now playing button stands for.
          away: mini.offersNowPlaying(p) ? p.currentTrack : null,
        ),
      );
    } catch (_) {
      // In isolated tests without MusicProvider in context
    }
    final palette = state?.palette;
    final targetAccent =
        ColorUtils.onDark(ColorUtils.getVibrantAccent(palette, scheme.primary));
    final away = state?.away;
    // Deliberately NOT gated on isPlayerExpanded, even though the accessory is
    // fully covered once the player is open.
    //
    // Tempting, and wrong: the flag flips at the halfway point of the opening
    // flight, so gating on it reconfigures the glass bar - re-measuring it,
    // re-laying the tabs out and re-running its blur - in the middle of the
    // transition. Trading a permanently-visible widget for a relayout of the
    // most expensive widget in the app at the worst possible moment is a bad
    // bargain. Left alone.
    final bottomAccessoryEnabled = state?.shows ?? false;

    // In the place a put-away mini player leaves, one of the bar's own round
    // buttons with the cover on it. It opens the player and brings the pill
    // back.
    lgw.GlassTabBarExtraButton? nowPlaying(double size) => away == null
        ? null
        : lgw.GlassTabBarExtraButton(
            icon: nowPlayingCover(away, size - 16),
            label: 'Now playing, ${away.trackName}',
            size: size,
            collapseOnSearchFocus: false,
            onTap: () {
              mini.restore();
              onExpandPlayer?.call();
            },
          );

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(begin: targetAccent, end: targetAccent),
      duration: Motion.colour,
      curve: Motion.standard,
      builder: (context, animatedAccent, child) {
        final albumAccent = animatedAccent ?? targetAccent;

        final tabs = [
          for (final item in items)
            lgw.GlassTab(
              icon: item.icon,
              activeIcon: item.activeIcon,
              label: item.label,
            ),
        ];

        final glassSettings = lgw.LiquidGlassSettings(
          thickness: spec.barThickness,
          blur: spec.barBlur,
          chromaticAberration: spec.barChromatic,
          lightIntensity: spec.barLight,
          refractiveIndex: 1.18,
          saturation: spec.barSaturation,
          ambientStrength: spec.barAmbient,
          glassColor: Color.lerp(spec.barTint, albumAccent.withValues(alpha: 0.08), spec.frosted ? 0.22 : 0.35) ?? spec.barTint,
        );

        final indicatorSettings = lgw.LiquidGlassSettings(
          thickness: spec.frosted ? 14 : 22,
          blur: 0,
          chromaticAberration: spec.indicatorChromatic,
          lightIntensity: 1.0,
          refractiveIndex: 1.12,
          ambientStrength: 1.0,
          ambientRim: 0.25,
          glassColor: albumAccent.withValues(alpha: 0.16),
        );

        final accessory = MiniPlayer(onExpand: onExpandPlayer);

        if (searchMode) {
          return lgw.GlassTabBar.searchable(
            enableBlend: true,
            blendAmount: 12.0,
            spacing: 8.0,
            horizontalPadding: 16.0,
            verticalPadding: 9.0,
            barHeight: 62.0,
            searchBarHeight: 52.0,
            whitenAtBottom: false,
            indicatorExpansion: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            indicatorPinchStrength: spec.indicatorPinch,
            quality: spec.quality,
            backgroundQuality: spec.quality,
            indicatorColor: albumAccent.withValues(alpha: 0.24),
            selectedIconColor: albumAccent,
            selectedLabelColor: albumAccent,
            unselectedIconColor: Colors.white.withValues(alpha: 0.65),
            unselectedLabelColor: Colors.white.withValues(alpha: 0.65),
            interactionGlowColor: albumAccent.withValues(alpha: 0.38),
            settings: glassSettings,
            indicatorSettings: indicatorSettings,
            tabs: tabs,
            selectedIndex: currentIndex,
            onTabSelected: onTap,
            isSearchActive: true,
            extraButton: nowPlaying(52),
            bottomAccessory: bottomAccessoryEnabled ? accessory : null,
            bottomAccessoryHeight: 52.0,
            bottomAccessorySpacing: 8.0,
            bottomAccessoryEnabled: bottomAccessoryEnabled,
            searchConfig: lgw.GlassSearchBarConfig(
              hintText: 'Search songs, artists...',
              hintStyle: type_tokens.Type.searchHint(context),
              controller: searchController,
              focusNode: searchFocusNode,
              searchIcon: const Icon(Icons.search_rounded, size: 22),
              cancelIcon: const Icon(Icons.search_rounded, size: 22, color: Colors.white),
              cancelIconSize: 22,
              onSearchToggle: (active) => onSearchToggle?.call(active),
              onSubmitted: (query) {
                searchFocusNode?.unfocus();
                onSearchSubmitted?.call(query);
              },
              trailingBuilder: (ctx) => ValueListenableBuilder<TextEditingValue>(
                valueListenable: searchController ?? TextEditingController(),
                builder: (context, value, _) {
                  if (value.text.isEmpty) return const SizedBox.shrink();
                  return GestureDetector(
                    onTap: () {
                      searchController?.clear();
                      searchFocusNode?.requestFocus();
                    },
                    child: Icon(Icons.cancel_rounded,
                        size: 18,
                        color: scheme.onSurface.withValues(alpha: 0.4)),
                  );
                },
              ),
              onCancelTap: onSearchCancel,
              textColor: scheme.onSurface,
              cursorColor: albumAccent,
              autoFocusOnExpand: false,
            ),
          );
        }

        return lgw.GlassTabBar.minimizable(
          enableBlend: true,
          blendAmount: 12.0,
          spacing: 8.0,
          horizontalPadding: 16.0,
          verticalPadding: 9.0,
          barHeight: 62.0,
          minimizedBarHeight: 52.0,
          whitenAtBottom: false,
          indicatorExpansion: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          indicatorPinchStrength: spec.indicatorPinch,
          quality: spec.quality,
          backgroundQuality: spec.quality,
          indicatorColor: albumAccent.withValues(alpha: 0.24),
          // The bar must have a tab selected; it is just not shown as one.
          showIndicator: !searchLit,
          selectedIconColor: searchLit
              ? Colors.white.withValues(alpha: 0.65)
              : albumAccent,
          selectedLabelColor: searchLit
              ? Colors.white.withValues(alpha: 0.65)
              : albumAccent,
          unselectedIconColor: Colors.white.withValues(alpha: 0.65),
          unselectedLabelColor: Colors.white.withValues(alpha: 0.65),
          interactionGlowColor: albumAccent.withValues(alpha: 0.38),
          settings: glassSettings,
          indicatorSettings: indicatorSettings,
          tabs: tabs,
          selectedIndex: currentIndex,
          onTabSelected: onTap,
          extraButton: nowPlaying(62),
          minimizeController: bottomAccessoryEnabled ? minimizeController : null,
          onMinimizedTabTap: onMinimizedTabTap ?? () => minimizeController?.expand(),
          trailingButton: lgw.GlassTabBarTrailingButton(
            icon: Icon(Icons.search_rounded,
                size: 22, color: searchLit ? albumAccent : null),
            onTap: () => onSearchToggle?.call(true),
          ),
          bottomAccessory: bottomAccessoryEnabled ? accessory : null,
          bottomAccessoryHeight: 52.0,
          bottomAccessorySpacing: 8.0,
          bottomAccessoryEnabled: bottomAccessoryEnabled,
        );
      },
    );
  }
}

