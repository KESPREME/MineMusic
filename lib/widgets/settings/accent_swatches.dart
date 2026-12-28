// lib/widgets/settings/accent_swatches.dart
//
// The accent colours in one row, the custom one last. Used under the live
// miniature on the first page and on Appearance.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/tokens/motion.dart';
import '../../providers/accent_controller.dart';
import '../jelly_press.dart';
import 'accent_picker_sheet.dart';

class AccentSwatches extends StatelessWidget {
  const AccentSwatches({super.key});

  static const List<AccentPreset> _presets = [
    AccentPreset.peach,
    AccentPreset.amber,
    AccentPreset.rose,
    AccentPreset.ice,
    AccentPreset.mint,
    AccentPreset.violet,
  ];

  static String nameOf(AccentPreset p) =>
      '${p.name[0].toUpperCase()}${p.name.substring(1)}';

  /// Picking a colour means it: album-art matching steps aside, or the pick
  /// would change nothing on screen.
  static void pick(AccentController controller, AccentPreset preset) {
    controller.setAlbumAdaptive(false);
    controller.setPreset(preset);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.select<AccentController,
        ({AccentPreset preset, bool adaptive, Color accent})>((c) => (
          preset: c.preset,
          adaptive: c.isAlbumAdaptive,
          accent: c.accent,
        ));
    final controller = context.read<AccentController>();
    final custom = state.preset == AccentPreset.custom;

    return Row(
      children: [
        for (final p in _presets)
          Expanded(
            child: _Swatch(
              label: '${nameOf(p)} accent',
              color: AccentColors.of(p),
              selected: state.preset == p && !state.adaptive,
              onTap: () => pick(controller, p),
            ),
          ),
        Expanded(
          child: _Swatch(
            key: const ValueKey('accent_custom'),
            label: 'Custom accent colour',
            color: custom && !state.adaptive ? state.accent : null,
            selected: custom && !state.adaptive,
            onTap: () => showAccentPicker(context),
          ),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;

  /// Null: the "any colour" swatch, a hue ring.
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  static const List<Color> _hues = [
    Color(0xFFFF8A80),
    Color(0xFFFFE57F),
    Color(0xFFB9F6CA),
    Color(0xFF80D8FF),
    Color(0xFFB388FF),
    Color(0xFFFF8A80),
  ];

  @override
  Widget build(BuildContext context) {
    final size = selected ? 34.0 : 28.0;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        child: JellyPress(
          profile: JellyProfile.circle,
          haptic: JellyHaptic.selection,
          onTap: onTap,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.resolve(context, Motion.normal),
              curve: Motion.standard,
              width: size,
              height: size,
              // The gap between ring and colour is what says "this one".
              padding: EdgeInsets.all(selected ? 3 : 0),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? Colors.white : Colors.transparent,
                  width: 2,
                ),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  gradient:
                      color == null ? const SweepGradient(colors: _hues) : null,
                ),
                child: color == null
                    ? const Icon(Icons.add_rounded,
                        color: Color(0xCC000000), size: 16)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
