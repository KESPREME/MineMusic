import 'package:flutter/material.dart';
import '../theme/app_font.dart';

import '../theme/glass_tokens.dart';
import 'collection/collection_kit.dart' show glassToastLift;
import 'glass_surface.dart';

class GlassSnackBar extends StatelessWidget {
  final String message;

  /// A word at its end to press, such as Undo.
  final String? action;
  final VoidCallback? onAction;

  const GlassSnackBar(
      {super.key, required this.message, this.action, this.onAction});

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
    final action = this.action;
    if (action != null) return _withAction(context, screenW, action);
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

  Widget _withAction(BuildContext context, double screenW, String action) {
    final scheme = Theme.of(context).colorScheme;
    return GlassSurface(
      tier: GlassTier.floating,
      borderRadius: GlassTokens.radiusButton,
      padding: const EdgeInsets.only(left: 20, right: 6),
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: screenW > 120 ? screenW - 96 : 280),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                message,
                style: AppFont.style(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                minimumSize: const Size(64, 48),
              ),
              child: Text(
                action,
                style: AppFont.style(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void showGlassSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 2000),
  String? action,
  VoidCallback? onAction,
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
        child: GlassSnackBar(
          message: message,
          action: action,
          onAction: action == null
              ? null
              : () {
                  messenger.hideCurrentSnackBar(
                      reason: SnackBarClosedReason.action);
                  onAction?.call();
                },
        ),
      ),
      duration: duration,
    ),
  );
}
