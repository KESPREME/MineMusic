// lib/widgets/settings/items/backup_items.dart
//
// The row that leads to Backup and restore.

import 'package:flutter/material.dart';

import '../../../presentation/backup/backup_copy.dart';
import '../../themed_settings_screen.dart';
import '../settings_rows.dart';

class BackupItem extends StatelessWidget {
  const BackupItem({super.key});

  @override
  Widget build(BuildContext context) => SettingsNavRow(
        title: kBackupTitle,
        subtitle: kBackupRowDetail,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const ThemedBackupScreen()),
        ),
      );
}
