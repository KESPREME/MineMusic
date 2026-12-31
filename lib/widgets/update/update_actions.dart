// lib/widgets/update/update_actions.dart
//
// The one place that turns "the main button was pressed" into a call on the
// updater. The Software Update screen and the update sheet both use it, so a
// retry does the same thing from either.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/tokens/motion.dart';
import '../../services/app_platform.dart';
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../theme/app_font.dart';
import '../jelly_press.dart';
import 'update_copy.dart';

/// The app's updater, or null when the tree has none (a test, a preview). Screens
/// that merely MENTION updates (Settings) use this so they never depend on one.
UpdateService? maybeUpdateService(BuildContext context) {
  try {
    return Provider.of<UpdateService>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

Future<void> runUpdateAction(UpdateService service, UpdateAction action) async {
  switch (action) {
    case UpdateAction.check:
      await service.check(force: true);
    case UpdateAction.download:
      await service.download();
    case UpdateAction.cancel:
      service.cancel();
    case UpdateAction.install:
      await service.install();
    case UpdateAction.allow:
      await AppPlatform.openInstallSettings();
    case UpdateAction.retry:
      // Retry whichever step broke: an install that failed is installed again,
      // not downloaded again.
      if (service.state.failedDuring == UpdateStatus.installing) {
        await service.install();
      } else {
        await service.download();
      }
    case UpdateAction.openPage:
      final page = Uri.tryParse(service.release?.releaseUrl ?? '');
      if (page == null || page.scheme != 'https') return;
      try {
        await launchUrl(page, mode: LaunchMode.externalApplication);
      } catch (_) {
        // No browser: the screen still says what to do.
      }
    case UpdateAction.none:
      break;
  }
}

/// The main button: its label, colour and shape follow the state, and they
/// morph rather than jump.
class UpdateActionButton extends StatelessWidget {
  const UpdateActionButton({
    super.key,
    required this.copy,
    required this.onPressed,
    this.progress,
    this.live,
    this.quiet = false,
  });

  final UpdateCopy copy;
  final VoidCallback onPressed;

  /// 0..1 draws a fill inside the button while downloading.
  final double? progress;

  /// The same fill as it moves. Takes the place of [progress], and only
  /// repaints the fill.
  final ValueListenable<double>? live;

  /// Nothing here asks to be pressed (up to date): no accent.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final cancel = copy.action == UpdateAction.cancel;
    final plain = quiet || cancel || copy.busy;
    final fill = plain ? Colors.white.withValues(alpha: 0.08) : accent;
    final onFill = plain
        ? Colors.white
        : (ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : Colors.black);
    final enabled = !copy.busy && copy.action != UpdateAction.none;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    void press() {
      HapticFeedback.mediumImpact();
      onPressed();
    }

    final level = live ??
        (progress == null ? null : AlwaysStoppedAnimation<double>(progress!));

    return Semantics(
      button: true,
      enabled: enabled,
      label: copy.actionLabel,
      excludeSemantics: true,
      onTap: enabled ? press : null,
      child: JellyPress(
        enabled: enabled,
        haptic: JellyHaptic.none,
        borderRadius: 28,
        onTap: press,
        child: AnimatedContainer(
          duration: Motion.resolve(context, Motion.emphasized),
          curve: Motion.standard,
          constraints: const BoxConstraints(minHeight: 56),
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            color: fill,
            border: Border.all(
                color: Colors.white.withValues(alpha: plain ? 0.12 : 0)),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: plain ? 0 : 0.35),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (cancel && level != null)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter:
                          _ButtonFill(level, accent.withValues(alpha: 0.3)),
                    ),
                  ),
                ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: AnimatedSwitcher(
                  duration: Motion.resolve(context, Motion.normal),
                  switchInCurve: Motion.enter,
                  switchOutCurve: Motion.exit,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(
                        scale: Tween(begin: 0.92, end: 1.0).animate(anim),
                        child: child),
                  ),
                  child: Row(
                    key: ValueKey(
                        '${copy.action}-${copy.actionLabel}-${copy.busy}'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (copy.busy) ...[
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: still
                              ? Icon(Icons.hourglass_top_rounded,
                                  size: 18, color: onFill)
                              : CircularProgressIndicator(
                                  strokeWidth: 2.4, color: onFill),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Flexible(
                        child: Text(
                          copy.actionLabel,
                          textAlign: TextAlign.center,
                          style: AppFont.style(
                            color: onFill.withValues(
                                alpha: enabled || cancel ? 1 : 0.7),
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ButtonFill extends CustomPainter {
  _ButtonFill(this.level, this.color) : super(repaint: level);

  final ValueListenable<double> level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & Size(size.width * level.value.clamp(0.0, 1.0), size.height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ButtonFill old) =>
      old.level != level || old.color != color;
}
