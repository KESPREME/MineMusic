import 'package:flutter/material.dart';

import '../m3/pages/settings/m3_backup_page.dart';
import '../m3/pages/settings/m3_settings_page.dart';
import '../presentation/backup/app_restore_hooks.dart';
import '../presentation/backup/backup_controller.dart';
import '../presentation/backup/backup_files.dart';
import '../screens/backup_screen.dart';
import '../screens/settings_screen.dart';
import '../services/backup/backup_service.dart';
import 'themed_extra_screens.dart' show isM3Theme;

/// Themed Settings Screen Wrapper
/// Both themes draw the settings of the one registry.
class ThemedSettingsScreen extends StatelessWidget {
  const ThemedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      isM3Theme(context) ? const M3SettingsPage() : const SettingsScreen();
}

/// A settings page. It follows the theme, which Appearance can switch while
/// the page is open.
class ThemedSettingsSubPage extends StatelessWidget {
  const ThemedSettingsSubPage({super.key, required this.page, this.highlight});

  final SettingsPageId page;
  final String? highlight;

  @override
  Widget build(BuildContext context) => isM3Theme(context)
      ? M3SettingsSubPage(page: page, highlight: highlight)
      : SettingsSubPage(page: page, highlight: highlight);
}

/// Backup and restore. It follows the theme, which a restore can switch while
/// the page is open.
class ThemedBackupScreen extends StatefulWidget {
  const ThemedBackupScreen({super.key, this.controller});

  /// A test's own.
  final BackupController? controller;

  @override
  State<ThemedBackupScreen> createState() => _ThemedBackupScreenState();
}

class _ThemedBackupScreenState extends State<ThemedBackupScreen> {
  late final BackupController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ??
        BackupController(
          service: BackupService(),
          files: const SystemBackupFiles(),
          hooks: AppRestoreHooks(context),
        );
    _controller.init();
  }

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _controller,
        // Back leaves the chosen file first, and waits for a restore.
        builder: (context, child) => PopScope(
          canPop: _controller.stage != BackupStage.preview &&
              _controller.stage != BackupStage.restoring,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _controller.cancel();
          },
          child: child!,
        ),
        child: Builder(
          builder: (context) => isM3Theme(context)
              ? M3BackupPage(controller: _controller)
              : BackupScreen(controller: _controller),
        ),
      );
}
