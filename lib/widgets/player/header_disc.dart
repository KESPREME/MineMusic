import 'package:flutter/material.dart';

import '../jelly_press.dart';
import '../swap_icon.dart';

/// A round button of the player's landed header (favourite, options): the same
/// 36dp disc the lyrics morph lands on, so switching between Lyrics and Queue
/// moves nothing. The touch box around it is [box] square.
class HeaderDisc extends StatelessWidget {
  const HeaderDisc({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.iconColor = Colors.white,
  });

  static const double disc = 36, box = 44, icons = 19;

  final IconData icon;
  final Color iconColor;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      button: true,
      // The callers play their own haptic; the jelly adds none.
      child: JellyPress(
        profile: JellyProfile.circle,
        haptic: JellyHaptic.none,
        onTap: onTap,
        child: SizedBox.square(
          dimension: box,
          child: Center(
            child: Container(
              width: disc,
              height: disc,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.12),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 0.6,
                ),
              ),
              child: SwapIcon(icon, color: iconColor, size: icons),
            ),
          ),
        ),
      ),
    );
  }
}
