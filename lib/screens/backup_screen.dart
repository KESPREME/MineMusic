// Backup and restore in Liquid Glass.

import 'package:flutter/material.dart';

import '../presentation/backup/backup_controller.dart';
import '../presentation/backup/backup_copy.dart';
import '../services/backup/backup_service.dart';
import '../widgets/settings/glass_card.dart';
import '../widgets/settings/settings_rows.dart';
import '../widgets/settings/settings_scaffold.dart';
import '../widgets/settings/settings_style.dart';

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key, required this.controller});

  final BackupController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          final found = c.found;
          return SettingsPageScaffold(
            title: kBackupTitle,
            children: [
              Padding(
                key: const ValueKey('backup_intro'),
                padding: const EdgeInsets.fromLTRB(36, 0, 36, 16),
                child: Text('$kBackupIntro\n\n$kBackupNotInFile',
                    style: SettingsStyle.detail()),
              ),
              if (c.message != null)
                _Card(
                  key: const ValueKey('backup_message'),
                  child: Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          c.failed
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 22,
                          color: SettingsStyle.icon,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child:
                              Text(c.message!, style: SettingsStyle.title()),
                        ),
                      ],
                    ),
                  ),
                ),
              if (found != null) ...[
                _Card(
                  key: const ValueKey('backup_found'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(kBackupFound, style: SettingsStyle.title()),
                      ),
                      const SizedBox(height: 2),
                      Text(madeOn(found), style: SettingsStyle.detail()),
                      const SizedBox(height: 10),
                      for (final line in backupContents(found))
                        Text(line, style: SettingsStyle.title()),
                    ],
                  ),
                ),
                SettingsGroup(
                  key: const ValueKey('backup_choices'),
                  children: [
                    SettingsSwitchRow(
                      title: kBackupAlsoSettings,
                      subtitle: kBackupAlsoSettingsDetail,
                      value: c.withSettings,
                      onChanged: c.setWithSettings,
                    ),
                    SettingsNavRow(
                      title: kBackupAdd,
                      subtitle: kBackupAddDetail,
                      onTap: () => c.restore(RestoreMode.add),
                    ),
                    SettingsNavRow(
                      title: kBackupReplace,
                      subtitle: kBackupReplaceDetail,
                      onTap: () => c.restore(RestoreMode.replace),
                    ),
                    SettingsNavRow(title: kBackupCancel, onTap: c.cancel),
                  ],
                ),
              ] else ...[
                SettingsGroup(
                  key: const ValueKey('backup_actions'),
                  children: [
                    SettingsNavRow(
                      title: kBackupSave,
                      subtitle: c.stage == BackupStage.saving
                          ? kBackupSaving
                          : kBackupSaveDetail,
                      onTap: c.busy ? null : c.save,
                    ),
                    SettingsNavRow(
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
                if (c.undoSince != null) ...[
                  const SizedBox(height: 14),
                  SettingsGroup(
                    key: const ValueKey('backup_undo'),
                    children: [
                      SettingsNavRow(
                        title: kBackupUndo,
                        subtitle: undoDetail(c.undoSince!),
                        onTap: c.busy ? null : c.undo,
                      ),
                    ],
                  ),
                ],
              ],
            ],
          );
        },
      );
}

/// A pane of text, set like the groups of rows.
class _Card extends StatelessWidget {
  const _Card({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
        child: GlassCard(
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      );
}
