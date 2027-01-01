// Backup and restore in Material You.

import 'package:flutter/material.dart';

import '../../../presentation/backup/backup_controller.dart';
import '../../../presentation/backup/backup_copy.dart';
import '../../../services/backup/backup_service.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import 'm3_setting_rows.dart';

class M3BackupPage extends StatelessWidget {
  const M3BackupPage({super.key, required this.controller});

  final BackupController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          final found = c.found;
          final scheme = Theme.of(context).colorScheme;
          final type = M3Type.of(context);
          final quiet = type.baseline.bodyMedium!
              .copyWith(color: scheme.onSurfaceVariant);

          Widget card(Color fill, Widget child) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius:
                        BorderRadius.circular(M3Corners.largeIncreased),
                  ),
                  child:
                      Padding(padding: const EdgeInsets.all(16), child: child),
                ),
              );

          return M3Page(
            title: kBackupTitle,
            fadeUnderMini: true,
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
                      child: Text('$kBackupIntro\n\n$kBackupNotInFile',
                          style: quiet),
                    ),
                    if (c.message != null)
                      card(
                        c.failed
                            ? scheme.errorContainer
                            : scheme.secondaryContainer,
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            c.message!,
                            style: type.baseline.bodyLarge!.copyWith(
                                color: c.failed
                                    ? scheme.onErrorContainer
                                    : scheme.onSecondaryContainer),
                          ),
                        ),
                      ),
                    if (found != null) ...[
                      card(
                        scheme.surfaceContainerHigh,
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                kBackupFound,
                                style: type.emphasized.titleMedium!
                                    .copyWith(color: scheme.onSurface),
                              ),
                            ),
                            Text(madeOn(found), style: quiet),
                            const SizedBox(height: 12),
                            for (final line in backupContents(found))
                              Text(
                                line,
                                style: type.baseline.bodyLarge!
                                    .copyWith(color: scheme.onSurface),
                              ),
                          ],
                        ),
                      ),
                      M3SettingsGroup(
                        key: const ValueKey('backup_choices'),
                        children: [
                          M3SettingSwitch(
                            title: kBackupAlsoSettings,
                            subtitle: kBackupAlsoSettingsDetail,
                            value: c.withSettings,
                            onChanged: c.setWithSettings,
                          ),
                          M3SettingRow(
                            title: kBackupAdd,
                            subtitle: kBackupAddDetail,
                            onTap: () => c.restore(RestoreMode.add),
                          ),
                          M3SettingRow(
                            title: kBackupReplace,
                            subtitle: kBackupReplaceDetail,
                            onTap: () => c.restore(RestoreMode.replace),
                          ),
                          M3SettingRow(title: kBackupCancel, onTap: c.cancel),
                        ],
                      ),
                    ] else ...[
                      M3SettingsGroup(
                        key: const ValueKey('backup_actions'),
                        children: [
                          M3SettingRow(
                            title: kBackupSave,
                            subtitle: c.stage == BackupStage.saving
                                ? kBackupSaving
                                : kBackupSaveDetail,
                            onTap: c.busy ? null : c.save,
                          ),
                          M3SettingRow(
                            title: kBackupOpen,
                            subtitle: switch (c.stage) {
                              BackupStage.opening => kBackupOpening,
                              BackupStage.restoring => kBackupRestoring,
                              _ => kBackupOpenDetail,
                            },
                            onTap: c.busy ? null : c.open,
                          ),
                        ],
                      ),
                      if (c.undoSince != null)
                        M3SettingsGroup(
                          key: const ValueKey('backup_undo'),
                          children: [
                            M3SettingRow(
                              title: kBackupUndo,
                              subtitle: undoDetail(c.undoSince!),
                              onTap: c.busy ? null : c.undo,
                            ),
                          ],
                        ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      );
}
