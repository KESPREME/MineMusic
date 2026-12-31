// lib/widgets/bitchord_detail/detail_glass.dart
//
// Glass chrome for the album and artist pages (plan:
// docs/PLAN-glass-detail-pages.md). Material behaviour and numbers after
// BitChord's DetailScreen top bar and action row (GPLv3; no code copied).
//
// TWO KINDS (CONTEXT invariant 26). What scrolls with the page - the action row
// and its circles - is painted: only the ambient wash is behind it, and live
// glass there is a backdrop read per control per frame for the same pixels.
// What floats over the scrolling page ([DetailTopBar]) is live
// liquid_glass_widgets glass, with the bottom bar's settings and physics.
//
// TOUCH. Painted or live, a control inflates under the finger, leans after a
// drag, glows where it is touched and settles on release: [JellyPress] does it
// for the painted ones, the package for the live ones.
//
// HAPTICS. One buzz per touch, on confirm (lightImpact). There used to be a
// second, touch-down tick as well: two buzzes per tap.
//
// QUALITY. Standard everywhere ([DetailGlass.quality]): the package keeps
// premium for static, non-scrolling surfaces, and this chrome floats over a
// scrolling photo. One constant to flip if a device shows it can afford more.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;

import '../../design/glass/glass_materials.dart' show GlassPlacement;
import '../../design/glass/painted_glass.dart';
import '../../theme/app_font.dart';
import '../jelly_press.dart';
import '../picture_flight.dart';

abstract final class DetailGlass {
  /// A bar button / one slot of the top-right capsule.
  static const double barSize = 44;

  /// A circle in the action row, and the Play pill's height.
  static const double actionSize = 56;

  static const lgw.GlassQuality quality = lgw.GlassQuality.standard;

  /// The nav bar's glass, tinted a little by the cover.
  static lgw.LiquidGlassSettings material(Color accent) => lgw.LiquidGlassSettings(
        thickness: 24,
        blur: 24,
        chromaticAberration: 0.04,
        lightIntensity: 0.85,
        refractiveIndex: 1.18,
        saturation: 1.15,
        ambientStrength: 0.9,
        glassColor: Color.lerp(const Color(0x0EFFFFFF), accent.withValues(alpha: 0.08), 0.35) ??
            const Color(0x0EFFFFFF),
      );

  static Color glow(Color accent) => accent.withValues(alpha: 0.38);

  /// How hard a drag across a pill stretches it. The package's default is 0.5
  /// ("balanced"); these chrome buttons are small and meant to feel alive.
  static const double stretch = 0.7;

  /// The press of a painted circle: it inflates, as the live glass does, and
  /// springs back past rest on release.
  static const JellyProfile circlePress =
      JellyProfile(pressScale: 1.08, kick: -1.8, stretch: 0.08, glow: true);

  /// The same for the Play pill, which is wide and so moves less.
  static const JellyProfile pillPress =
      JellyProfile(pressScale: 1.04, kick: -1.0, stretch: 0.06, glow: true);
}

/// The shared glass layer for a group of live pills. Painted pills need none, so
/// unless [placement] floats this is just [child].
class DetailGlassScope extends StatelessWidget {
  const DetailGlassScope({
    super.key,
    required this.accent,
    required this.child,
    this.placement = GlassPlacement.content,
  });

  final Color accent;
  final Widget child;
  final GlassPlacement placement;

  @override
  Widget build(BuildContext context) => placement == GlassPlacement.content
      ? child
      : lgw.AdaptiveLiquidGlassLayer(
          settings: DetailGlass.material(accent),
          quality: DetailGlass.quality,
          child: child,
        );
}

/// A glass circle: back, shuffle, download. Press inflates it, a drag stretches
/// it, hold keeps it inflated. Painted in a page; [GlassPlacement.floating] over
/// moving content.
class DetailGlassCircle extends StatelessWidget {
  const DetailGlassCircle({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.child,
    this.size = DetailGlass.barSize,
    this.accent = Colors.white,
    this.iconColor = Colors.white,
    this.placement = GlassPlacement.content,
  }) : assert(icon != null || child != null);

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// Replaces the icon (a progress ring while downloading).
  final Widget? child;
  final double size;
  final Color accent;
  final Color iconColor;
  final GlassPlacement placement;

  void _tap() {
    HapticFeedback.lightImpact();
    onTap();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        // Or a screen reader is told of a button it cannot press.
        onTap: _tap,
        excludeSemantics: true,
        child: placement == GlassPlacement.content ? _painted() : _live(),
      );

  Widget _painted() => JellyPress(
        profile: DetailGlass.circlePress,
        haptic: JellyHaptic.light,
        borderRadius: size / 2,
        onTap: onTap,
        child: PaintedGlass(
          borderRadius: size / 2,
          look: PaintedGlassLook.lit,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: child ?? Icon(icon, size: size * 0.46, color: iconColor)),
          ),
        ),
      );

  Widget _live() {
    final glow = DetailGlass.glow(accent);
    return child != null
        ? lgw.GlassButton.custom(
            width: size,
            height: size,
            onTap: _tap,
            label: label,
            glowColor: glow,
            stretch: DetailGlass.stretch,
            excludeFromSemantics: true,
            child: Center(child: child),
          )
        : lgw.GlassButton(
            icon: Icon(icon),
            iconSize: size * 0.46,
            iconColor: iconColor,
            width: size,
            height: size,
            onTap: _tap,
            label: label,
            glowColor: glow,
            stretch: DetailGlass.stretch,
            excludeFromSemantics: true,
          );
  }
}

/// The Play pill: frosted white glass with a dark label, painted.
class DetailGlassPill extends StatelessWidget {
  const DetailGlassPill({
    super.key,
    required this.onTap,
    this.label = 'Play',
    this.width,
    this.height = DetailGlass.actionSize,
  }) : iconOnly = false;

  /// The same frosted glass as a circle with just the play glyph (the artist
  /// page's big Play).
  const DetailGlassPill.disc({
    super.key,
    required this.onTap,
    this.label = 'Play',
    double size = 70,
  })  : width = size,
        height = size,
        iconOnly = true;

  final VoidCallback onTap;
  final String label;
  final double? width;
  final double height;
  final bool iconOnly;

  void _tap() {
    HapticFeedback.lightImpact();
    onTap();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height / 2);
    final face = DecoratedBox(
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: radius,
          side: const BorderSide(color: Color(0x73FFFFFF)),
        ),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xEDFFFFFF), Color(0xD6FFFFFF)],
        ),
      ),
      child: SizedBox(
        width: width,
        height: height,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: width == null ? 24 : 0),
          child: Center(
            widthFactor: width == null ? 1 : null,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.play_arrow_rounded, color: Colors.black, size: iconOnly ? 40 : 28),
                  if (!iconOnly) ...[
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: AppFont.style(
                        color: Colors.black,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: label,
      onTap: _tap,
      excludeSemantics: true,
      child: JellyPress(
        profile: DetailGlass.pillPress,
        haptic: JellyHaptic.light,
        borderRadius: height / 2,
        onTap: onTap,
        child: face,
      ),
    );
  }
}

/// [ leading ]  [ ▶ Play ]  [ trailing ] - the action row of both pages.
class DetailActionRow extends StatelessWidget {
  const DetailActionRow({
    super.key,
    required this.leading,
    required this.onPlay,
    required this.trailing,
    required this.accent,
    this.playLabel = 'Play',
  });

  final Widget leading;
  final Widget trailing;
  final VoidCallback onPlay;
  final String playLabel;

  /// Painted glass takes no tint; kept for the callers that pass it.
  final Color accent;

  static const double gap = 14;
  static const double maxPillWidth = 240;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Room for the press to inflate without being clipped by the sliver.
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
      child: LayoutBuilder(
        builder: (context, c) {
          final room = c.maxWidth - DetailGlass.actionSize * 2 - gap * 2;
          final pill = room.clamp(120.0, maxPillWidth);
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              leading,
              const SizedBox(width: gap),
              DetailGlassPill(onTap: onPlay, label: playLabel, width: pill),
              const SizedBox(width: gap),
              trailing,
            ],
          );
        },
      ),
    );
  }
}

/// One tap target in a [DetailGlassCapsule].
@immutable
class DetailGlassSlot {
  const DetailGlassSlot({
    required this.label,
    this.icon,
    this.child,
    this.onTap,
    this.menuItems,
    this.menuWidth = 224,
  })  : assert(icon != null || child != null),
        assert(onTap != null || menuItems != null);

  final String label;
  final IconData? icon;

  /// Replaces the icon (the account picture).
  final Widget? child;
  final VoidCallback? onTap;

  /// When set, the slot opens this liquid menu (GlassMenuItem / dividers)
  /// instead of calling [onTap].
  final List<Widget>? menuItems;
  final double menuWidth;
}

/// The top-right capsule of both pages: ONE glass body that inflates, stretches
/// and glows as a whole under the finger (the bottom bar's behaviour), with
/// each icon its own tap target that pops under the finger.
///
/// The body's own tap does nothing; the slots sit above it and win the tap
/// (the innermost recogniser takes the arena). The body's physics listens with
/// a raw pointer listener, so it moves whether or not a slot takes the tap.
class DetailGlassCapsule extends StatelessWidget {
  const DetailGlassCapsule({super.key, required this.slots, this.accent = Colors.white});

  final List<DetailGlassSlot> slots;
  final Color accent;

  static const double slotWidth = 46;
  static const double padding = 4;

  /// The capsule's width, for layouts that must leave room for it.
  static double widthFor(int slots) => slots * slotWidth + padding * 2;

  @override
  Widget build(BuildContext context) {
    final w = widthFor(slots.length);
    const h = DetailGlass.barSize;
    return lgw.GlassButton.custom(
      width: w,
      height: h,
      shape: const lgw.LiquidRoundedSuperellipse(borderRadius: h / 2),
      onTap: () {},
      label: '',
      glowColor: DetailGlass.glow(accent),
      stretch: 0.6,
      excludeFromSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: padding),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final s in slots) _CapsuleSlot(slot: s)],
        ),
      ),
    );
  }
}

class _CapsuleSlot extends StatefulWidget {
  const _CapsuleSlot({required this.slot});

  final DetailGlassSlot slot;

  @override
  State<_CapsuleSlot> createState() => _CapsuleSlotState();
}

class _CapsuleSlotState extends State<_CapsuleSlot> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.slot;
    final icon = slot.child ?? Icon(slot.icon, color: Colors.white, size: 22);

    Widget tappable(VoidCallback onTap) => Semantics(
          button: true,
          label: slot.label,
          onTap: onTap,
          excludeSemantics: true,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _set(true),
            onPointerUp: (_) => _set(false),
            onPointerCancel: (_) => _set(false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                onTap();
              },
              // Pops under the finger and settles with a small overshoot.
              child: AnimatedScale(
                scale: _down ? 1.18 : 1.0,
                duration: Duration(milliseconds: _down ? 110 : 260),
                curve: _down ? Curves.easeOutCubic : Curves.easeOutBack,
                child: SizedBox(
                  width: DetailGlassCapsule.slotWidth,
                  height: DetailGlass.barSize,
                  child: Center(child: icon),
                ),
              ),
            ),
          ),
        );

    final items = slot.menuItems;
    if (items != null) {
      return _BackClosingMenu(
        menuWidth: slot.menuWidth,
        triggerBuilder: tappable,
        items: items,
      );
    }
    return tappable(slot.onTap!);
  }
}

/// A [lgw.GlassMenu] that system Back closes.
///
/// The package draws its menu in an overlay and tells the navigator nothing, so
/// Back popped the whole page from under an open menu. While it is open the
/// route refuses a requested pop (Back, the back button, the predictive
/// gesture) and closes the menu instead. A pop the app makes itself still goes
/// through, and the package drops the menu with the page.
class _BackClosingMenu extends StatefulWidget {
  const _BackClosingMenu({required this.menuWidth, required this.items, required this.triggerBuilder});

  final double menuWidth;
  final List<Widget> items;
  final Widget Function(VoidCallback toggle) triggerBuilder;

  @override
  State<_BackClosingMenu> createState() => _BackClosingMenuState();
}

class _BackClosingMenuState extends State<_BackClosingMenu> {
  /// The least space between a menu and the screen edge or a system bar.
  static const double _margin = 12;

  final _menu = lgw.GlassMenuController();
  bool _open = false;
  int _closes = 0;

  /// The package says when a menu closes but not when it opens: a toggle that
  /// closed nothing and left one showing has opened it.
  void _toggle(VoidCallback toggle) {
    final closes = _closes;
    toggle();
    if (closes == _closes && _menu.isOpen) _set(true);
  }

  void _closed() {
    _closes++;
    _set(false);
  }

  void _set(bool open) {
    if (mounted && _open != open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    // Wider with larger text, so the labels still fit, and never wider than
    // the screen. The package leaves the menu where it grows, off the screen
    // if need be, unless it is told to keep it inside.
    final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
    final room = MediaQuery.sizeOf(context).width -
        MediaQuery.viewPaddingOf(context).horizontal -
        _margin * 2;
    return PopScope<Object?>(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _open) _menu.close();
      },
      child: lgw.GlassMenu(
        controller: _menu,
        onClose: _closed,
        menuWidth: math.min(widget.menuWidth * textScale, room),
        autoAdjustToScreen: true,
        menuPadding: const EdgeInsets.all(_margin),
        triggerBuilder: (context, toggle) => widget.triggerBuilder(() => _toggle(toggle)),
        items: widget.items,
      ),
    );
  }
}

/// The overlay bar over a detail page: a back circle on the left, the glass
/// capsule on the right, and the page title between them once the header has
/// scrolled away. Sits ABOVE the scroll view (never inside it).
///
/// Only the scrim under the bar and the title's fade follow the scroll offset.
/// Each is a [ValueNotifier] moved by one scroll listener and read by the
/// smallest widget that paints it, so the glass layer, the back circle and the
/// capsule are built once, not once per scrolled pixel. Both values settle (the
/// scrim at [titleAppearsAt], the title 60 px later) and a notifier ignores a
/// value it already holds, so a scroll beyond that rebuilds nothing here.
///
/// The title fades through its own colour, never through an `Opacity`: nothing
/// may fade above or around a glass lens (CONTEXT.md invariant 17), and a
/// colour fade needs no offscreen layer.
class DetailTopBar extends StatefulWidget {
  const DetailTopBar({
    super.key,
    required this.controller,
    required this.title,
    required this.background,
    required this.slots,
    this.accent = Colors.white,
    this.titleAppearsAt = 240,
    this.onBack,
  });

  final ScrollController controller;
  final String title;

  /// The page's darkest colour; the scrim under the bar is made of it.
  final Color background;
  final List<DetailGlassSlot> slots;
  final Color accent;

  /// Scroll offset at which the title starts to appear.
  final double titleAppearsAt;
  final VoidCallback? onBack;

  @override
  State<DetailTopBar> createState() => _DetailTopBarState();
}

class _DetailTopBarState extends State<DetailTopBar> {
  /// Scroll distance over which the backing reaches full strength: rows are
  /// under the bar long before the title is due.
  static const double _scrimRamp = 72;

  /// 0..1 across the first [_scrimRamp] px of scroll.
  final _scrim = ValueNotifier<double>(0);

  /// 0..1 across the 60 px after that.
  final _titleFade = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(DetailTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
    // A new controller or a new titleAppearsAt (a rotation) moves both values.
    _sync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _scrim.dispose();
    _titleFade.dispose();
    super.dispose();
  }

  void _sync() {
    final c = widget.controller;
    final off = c.hasClients && c.position.hasPixels ? c.offset : 0.0;
    _scrim.value = (off / _scrimRamp).clamp(0.0, 1.0);
    _titleFade.value = ((off - widget.titleAppearsAt) / 60).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // The title sits between the back circle and the capsule, against the back
    // circle: centring it left it a sliver beside a three-action capsule.
    final side = EdgeInsets.only(
      left: DetailGlass.barSize + 12,
      right: DetailGlassCapsule.widthFor(widget.slots.length) + 12,
    );
    final background = widget.background;
    final titleStyle = AppFont.style(
      color: Colors.white,
      fontSize: 17,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
    );
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      // Slides into place where a picture flies to the page: never faded.
      child: PictureStage(
        index: kStageBar,
        child: Stack(
        children: [
          // Gradient-only: content scrolling under the bar is dimmed, not
          // blurred, and there is no edge to see.
          IgnorePointer(
            child: ValueListenableBuilder<double>(
              valueListenable: _scrim,
              builder: (context, scrim, _) => Container(
                height: top + 92,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      background.withValues(alpha: 0.95 * scrim),
                      background.withValues(alpha: 0.90 * scrim),
                      background.withValues(alpha: 0.55 * scrim),
                      background.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.52, 0.74, 1.0],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12, top + 8, 12, 0),
            child: DetailGlassScope(
              accent: widget.accent,
              placement: GlassPlacement.floating,
              child: SizedBox(
                height: DetailGlass.barSize,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Padding(
                          padding: side,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ValueListenableBuilder<double>(
                              valueListenable: _titleFade,
                              // Not in the tree while invisible, as `Opacity(0)`
                              // hid it from paint and from semantics.
                              builder: (context, fade, _) => fade == 0
                                  ? const SizedBox.shrink()
                                  : Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: titleStyle.copyWith(color: Colors.white.withValues(alpha: fade)),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        DetailGlassCircle(
                          icon: Icons.arrow_back_rounded,
                          label: 'Back',
                          accent: widget.accent,
                          placement: GlassPlacement.floating,
                          onTap: widget.onBack ?? () => Navigator.maybePop(context),
                        ),
                        const Spacer(),
                        DetailGlassCapsule(slots: widget.slots, accent: widget.accent),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
