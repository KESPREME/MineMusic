// lib/widgets/settings/settings_segmented.dart
//
// A choice between a few named options, as one pill with a thumb that slides to
// the pick: Glass rendering (Auto / Refraction / Frosted), streaming quality
// (Auto / 64 / 128 / 256 / 320), anything that used to be a dialog with radio
// buttons. One tap instead of three, and the whole set stays visible.
//
// The thumb glides to the pick and stops on it (no overshoot: it is a state
// change), each segment flexes under the finger like the rest of the app's
// controls, and every segment is a real semantic button with a selected state.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import '../../theme/app_font.dart';
import '../jelly_press.dart';
import '../liquid_switch.dart';

class SettingsSegmented<T> extends StatelessWidget {
  const SettingsSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.height = 48,
    this.semanticPrefix,
  });

  /// (value, label) in display order.
  final List<(T, String)> options;

  /// The current value, or null when none of the options is in force.
  final T? selected;
  final ValueChanged<T> onChanged;
  final double height;

  /// Spoken before each label ("Wi-Fi quality").
  final String? semanticPrefix;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final index = options.indexWhere((o) => o.$1 == selected);
    final n = options.length;

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(height / 2),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Stack(
        children: [
          if (index >= 0)
            AnimatedAlign(
              duration: reduce ? Duration.zero : Motion.emphasized,
              curve: Motion.standard,
              alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
              child: FractionallySizedBox(
                widthFactor: 1 / n,
                heightFactor: 1,
                child: Container(
                  margin: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(height / 2),
                    // The accent itself, lit softly from above.
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.lerp(accent, Colors.white, 0.28)!,
                        accent,
                      ],
                      stops: const [0.0, 0.6],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final o in options)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: o.$1 == selected,
                    label: semanticPrefix == null ? o.$2 : '$semanticPrefix ${o.$2}',
                    excludeSemantics: true,
                    child: JellyPress(
                      profile: JellyProfile.icon,
                      haptic: JellyHaptic.none,
                      onTap: () {
                        if (o.$1 == selected) return;
                        HapticFeedback.selectionClick();
                        onChanged(o.$1);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: Motion.normal,
                          style: AppFont.style(
                            fontSize: 13.5,
                            fontWeight:
                                o.$1 == selected ? FontWeight.w800 : FontWeight.w600,
                            color: o.$1 == selected
                                ? LiquidSwitch.inkOn(accent)
                                : Colors.white60,
                          ),
                          // Shrinks rather than clips at large text sizes.
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(o.$2, maxLines: 1),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
