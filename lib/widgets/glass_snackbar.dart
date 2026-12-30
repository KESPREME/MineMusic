import 'package:flutter/material.dart';
import '../theme/app_font.dart';

import '../theme/glass_tokens.dart';
import 'collection/collection_kit.dart' show glassToastLift;
import 'glass_surface.dart';

class GlassSnackBar extends StatelessWidget {
  final String message;

  const GlassSnackBar({super.key, required this.message});

  static void show(
    BuildContext context, {
    required String message,
    Duration duration = const Duration(milliseconds: 2000),
  }) {
    showGlassSnackBar(context, message, duration: duration);
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    return GlassSurface(
      tier: GlassTier.floating,
      borderRadius: GlassTokens.radiusButton,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: screenW > 120 ? screenW - 96 : 280,
        ),
        child: Text(
          message,
          style: AppFont.style(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

void showGlassSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 2000),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  // Among the rows in the shell, and under the mini player on a pushed page,
  // where the fixed distance stood.
  final lift = glassToastLift(context) ?? 88;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      behavior: SnackBarBehavior.floating, // Pill style float
      margin: EdgeInsets.fromLTRB(40, 20, 40, lift), // Float above bottom bar
      padding: EdgeInsets.zero,
      content: Center(
        // Center content to make it look like a pill rather than full width
        child: GlassSnackBar(message: message),
      ),
      duration: duration,
    ),
  );
}
