// lib/widgets/settings/update_notice.dart
//
// An update waiting, at the top of Settings, with the download's progress in
// it. Zero height when there is none, so nothing moves. It is compact and
// quiet: a small ring, two lines and the way in. While downloading, only the
// ring, the line and the figures move.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import '../../screens/software_update_screen.dart';
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../theme/app_font.dart';
import '../../utils/update_format.dart';
import '../home_sections.dart' show PressableScale;
import '../update/update_copy.dart';
import '../update/update_hero.dart' show updateTint;
import '../update/update_view.dart';
import 'glass_card.dart';
import 'settings_style.dart';

class UpdateNotice extends StatefulWidget {
  const UpdateNotice({super.key, required this.service});

  final UpdateService service;

  @override
  State<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends State<UpdateNotice>
    with SingleTickerProviderStateMixin {
  late final GlidingProgress _progress = GlidingProgress(
    vsync: this,
    source: widget.service,
    read: () => updateProgressOf(widget.service.state),
  );

  UpdateService get service => widget.service;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _progress.reduced =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  UpdateCopy _copy() =>
      describeUpdate(service.state, service.installed, DateTime.now());

  /// The second line, read again at every tick.
  String _line() {
    final r = service.release;
    return service.status == UpdateStatus.available && r != null
        ? 'Mine Music ${releaseLabel(r.version, r.build, installed: service.installed.versionName)} is ready to download'
        : _copy().subtitle;
  }

  @override
  Widget build(BuildContext context) =>
      UpdateSelector<(bool, UpdatePhase)>(
        listenable: service,
        select: () => (service.hasUpdate, updatePhase(service)),
        builder: (context, _, __) => AnimatedSize(
          duration: Motion.resolve(context, Motion.sheet),
          curve: Motion.standard,
          alignment: Alignment.topCenter,
          child: !service.hasUpdate
              ? const SizedBox(width: double.infinity)
              : _card(context),
        ),
      );

  Widget _card(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final status = service.status;
    final copy = _copy();
    final look = updateLook(service.state);
    final tint = updateTint(look, copy.tone, accent);
    final downloading = status == UpdateStatus.downloading;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: PressableScale(
            onTap: () {
              HapticFeedback.lightImpact();
              SoftwareUpdateScreen.open(context);
            },
            child: GlassCard(
              tint: accent.withValues(alpha: 0.1),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                child: Row(
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _MiniRing(
                          downloading ? _progress : null,
                          tint,
                          full: status == UpdateStatus.ready,
                        ),
                        child: SizedBox.square(
                          dimension: 38,
                          child: Icon(
                            status == UpdateStatus.ready
                                ? Icons.check_rounded
                                : status == UpdateStatus.failed
                                    ? Icons.priority_high_rounded
                                    : Icons.arrow_downward_rounded,
                            size: 20,
                            color: tint,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            status == UpdateStatus.available
                                ? 'Update available'
                                : copy.title,
                            style: AppFont.style(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 16),
                          ),
                          const SizedBox(height: 2),
                          UpdateSelector<String>(
                            listenable: service,
                            select: _line,
                            builder: (context, line, _) => Text(
                              line,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: SettingsStyle.detail().copyWith(
                                color: const Color(0xC7FFFFFF),
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: SettingsStyle.secondary),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The ring round the notice's sign: faint, full when ready, or filled as far
/// as the download.
class _MiniRing extends CustomPainter {
  _MiniRing(this.progress, this.color, {required this.full})
      : super(repaint: progress);

  final ValueListenable<double>? progress;
  final Color color;
  final bool full;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: full ? 0.8 : 0.2);
    canvas.drawOval(rect, paint);
    final value = progress?.value.clamp(0.0, 1.0) ?? 0;
    if (value <= 0) return;
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * value, false,
        paint..color = color);
  }

  @override
  bool shouldRepaint(_MiniRing old) =>
      old.progress != progress || old.color != color || old.full != full;
}
