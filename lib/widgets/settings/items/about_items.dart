// lib/widgets/settings/items/about_items.dart
//
// The rows on the About page, and the credit link the footer shares.

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../presentation/welcome/welcome_gate.dart';
import '../../../screens/software_update_screen.dart';
import '../../../services/app_platform.dart';
import '../../update/update_actions.dart';
import '../settings_rows.dart';

const String kCreditName = 'KESPREME';
const String kCreditUrl = 'https://github.com/KESPREME';

Future<void> openCredit() async {
  final uri = Uri.parse(kCreditUrl);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// The dot that says an update is waiting.
class UpdateDot extends StatelessWidget {
  const UpdateDot({super.key});

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('update_dot'),
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).colorScheme.primary,
        ),
      );
}

class VersionItem extends StatefulWidget {
  const VersionItem({super.key});

  @override
  State<VersionItem> createState() => _VersionItemState();
}

class _VersionItemState extends State<VersionItem> {
  late final Future<AppInfo> _info = AppPlatform.info();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppInfo>(
      future: _info,
      builder: (context, snap) {
        final info = snap.data;
        return SettingsNavRow(
          title: 'Version',
          value: info != null && info.isKnown
              ? '${info.versionName} (${info.versionCode})'
              : 'Mine Music',
          onTap: null,
        );
      },
    );
  }
}

class SoftwareUpdateItem extends StatelessWidget {
  const SoftwareUpdateItem({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = maybeUpdateService(context);
    Widget row(String subtitle, {bool waiting = false}) => SettingsNavRow(
          title: 'Software update',
          subtitle: subtitle,
          marker: waiting ? const UpdateDot() : null,
          onTap: () => SoftwareUpdateScreen.open(context),
        );
    if (updates == null) return row('Check for updates');
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => row(
        UpdateEntryPoint.subtitle(updates, DateTime.now()),
        waiting: updates.hasUpdate,
      ),
    );
  }
}

/// The welcome again, over the running app.
class IntroductionItem extends StatelessWidget {
  const IntroductionItem({super.key});

  @override
  Widget build(BuildContext context) => SettingsNavRow(
        title: 'See the introduction again',
        onTap: () => WelcomeGate.maybeOf(context)?.replay(),
      );
}

class SourceItem extends StatelessWidget {
  const SourceItem({super.key});

  @override
  Widget build(BuildContext context) => const SettingsNavRow(
        title: 'Source',
        value: 'InnerTube',
        onTap: null,
      );
}

class CreditItem extends StatelessWidget {
  const CreditItem({super.key});

  @override
  Widget build(BuildContext context) => const SettingsNavRow(
        title: 'Made by',
        value: kCreditName,
        onTap: openCredit,
      );
}

class LicencesItem extends StatelessWidget {
  const LicencesItem({super.key});

  @override
  Widget build(BuildContext context) => SettingsNavRow(
        title: 'Licences',
        onTap: () => showLicensePage(
          context: context,
          applicationName: 'Mine Music',
        ),
      );
}
