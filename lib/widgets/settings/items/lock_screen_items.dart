// lib/widgets/settings/items/lock_screen_items.dart
//
// The settings on the Lock screen page: the player, "show while paused", the
// sheet that explains the access it needs, and the note about phones that ask
// for more.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/lock_screen/lock_screen_settings.dart';
import '../../../theme/glass_theme.dart';
import '../settings_rows.dart';
import '../settings_sheet.dart';
import '../settings_style.dart';

const String kLockScreenAccessRemoved =
    'Off: \u201cDisplay over other apps\u201d was turned off for Mine Music';

const String kLockScreenVendorHint =
    'On Xiaomi, Oppo and Vivo phones you may also need to allow '
    '\u201cShow on lock screen\u201d and \u201cDisplay pop-up windows while '
    'running in background\u201d in Android\u2019s settings for Mine Music.';

/// Rebuilds with the lock screen settings, and reads them the first time.
class _WithSettings extends StatefulWidget {
  const _WithSettings(this.builder);

  final Widget Function(BuildContext context, LockScreenSettings settings)
      builder;

  @override
  State<_WithSettings> createState() => _WithSettingsState();
}

class _WithSettingsState extends State<_WithSettings> {
  final LockScreenSettings _settings = LockScreenSettings.instance;

  @override
  void initState() {
    super.initState();
    _settings.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _settings,
        builder: (context, _) => widget.builder(context, _settings),
      );
}

class LockScreenPlayerItem extends StatelessWidget {
  const LockScreenPlayerItem({super.key});

  Future<void> _set(
    BuildContext context,
    LockScreenSettings settings,
    bool on,
  ) async {
    if (!on) return settings.turnOff();
    final needsAccess = await settings.turnOn();
    if (!needsAccess || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (await explainLockScreenAccess(context) != true) return;
    if (!await settings.openAccessPage()) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Allow \u201cDisplay over other apps\u201d for Mine '
              'Music in Android\u2019s settings')));
    }
  }

  @override
  Widget build(BuildContext context) => _WithSettings(
        (context, settings) => SettingsSwitchRow(
          title: 'Lock screen player',
          subtitle: settings.accessRemoved
              ? kLockScreenAccessRemoved
              : 'A full-screen player when you wake the phone while music plays',
          value: settings.enabled,
          onChanged: (on) => _set(context, settings, on),
        ),
      );
}

class LockScreenPausedItem extends StatelessWidget {
  const LockScreenPausedItem({super.key});

  @override
  Widget build(BuildContext context) => _WithSettings(
        (context, settings) => SettingsSwitchRow(
          title: 'Show while paused',
          subtitle: 'The player also appears when a song is paused',
          value: settings.showWhilePaused,
          onChanged: settings.setShowWhilePaused,
        ),
      );
}

/// The value beside "Lock screen" on the first page.
class LockScreenState extends StatelessWidget {
  const LockScreenState({super.key, required this.builder});

  final Widget Function(String value) builder;

  @override
  Widget build(BuildContext context) => _WithSettings(
        (context, settings) => builder(settings.enabled ? 'On' : 'Off'),
      );
}

/// Under the switches on the page.
class LockScreenHint extends StatelessWidget {
  const LockScreenHint({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(36, 12, 36, 0),
        child: Text(kLockScreenVendorHint, style: SettingsStyle.detail()),
      );
}

/// What the access is for, before Android's page is opened. True to go on.
Future<bool?> explainLockScreenAccess(BuildContext context) {
  return showSettingsSheet<bool>(
    context,
    builder: (sheet) {
      final accent = Theme.of(sheet).colorScheme.primary;
      Widget line(IconData icon, String head, String body) => Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: SettingsStyle.icon),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(head, style: SettingsStyle.title()),
                        const SizedBox(height: 2),
                        Text(body, style: SettingsStyle.detail()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'One permission first',
            style: SettingsStyle.title()
                .copyWith(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          line(
              Icons.layers_outlined,
              'Display over other apps',
              'Android only lets an app open a screen from the background with '
                  'this. Mine Music uses it for this player and draws nothing '
                  'over other apps.'),
          line(
              Icons.lock_outline_rounded,
              'On a locked phone',
              'The cover, song and lyrics can be seen and the player\u2019s '
                  'buttons work. Your PIN and fingerprint still guard '
                  'everything else.'),
          const SizedBox(height: 4),
          FilledButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.pop(sheet, true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: GlassTheme.onAccent(accent),
              minimumSize: const Size.fromHeight(52),
            ),
            child: Text(
              'Open settings',
              style: SettingsStyle.title()
                  .copyWith(color: GlassTheme.onAccent(accent)),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(sheet, false),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text('Not now', style: SettingsStyle.title()),
          ),
        ],
      );
    },
  );
}
