// lib/widgets/settings/update_notice.dart
//
// An update waiting, at the top of Settings, with the download's progress in
// it. Zero height when there is none, so nothing moves.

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
import 'glass_card.dart';
import 'settings_style.dart';

class UpdateNotice extends StatelessWidget {
  const UpdateNotice({super.key, required this.service});

  final UpdateService service;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final copy = describeUpdate(
            service.state, service.installed, DateTime.now());
        final r = service.release;
        final available = service.status == UpdateStatus.available;
        final downloading = service.status == UpdateStatus.downloading;
        void open() {
          HapticFeedback.lightImpact();
          SoftwareUpdateScreen.open(context);
        }

        return AnimatedSize(
          duration: Motion.resolve(context, Motion.sheet),
          curve: Motion.standard,
          alignment: Alignment.topCenter,
          child: !service.hasUpdate
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: PressableScale(
                    onTap: open,
                    child: GlassCard(
                      tint: accent.withValues(alpha: 0.12),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.system_update_alt_rounded,
                                  size: 22, color: accent),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      available
                                          ? 'Update available'
                                          : copy.title,
                                      style: AppFont.style(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      available && r != null
                                          ? 'Mine Music ${releaseLabel(r.version, r.build, installed: service.installed.versionName)} is ready to download'
                                          : copy.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: SettingsStyle.detail().copyWith(
                                          color: const Color(0xC7FFFFFF)),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded,
                                  color: SettingsStyle.secondary),
                            ],
                          ),
                          if (downloading) ...[
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: service.progress <= 0
                                    ? null
                                    : service.progress,
                                minHeight: 4,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.14),
                                valueColor: AlwaysStoppedAnimation(accent),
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
      },
    );
  }
}
