// lib/screens/settings/root_sections.dart
//
// The lower parts of the first page: the Look picture, the list of pages with
// what each is set to, and the footer.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/music_source.dart';
import '../../providers/music_provider.dart';
import '../../services/app_platform.dart';
import '../../services/update/update_service.dart';
import '../../theme/app_font.dart';
import '../../widgets/home_sections.dart' show PressableScale;
import '../../widgets/settings/accent_swatches.dart';
import '../../widgets/settings/items/about_items.dart';
import '../../widgets/settings/items/storage_items.dart';
import '../../widgets/settings/look_miniature.dart';
import '../../widgets/settings/settings_rows.dart';
import '../../widgets/settings/settings_style.dart';
import '../../widgets/update/update_actions.dart';
import '../software_update_screen.dart';
import 'settings_registry.dart';
import 'settings_sub_page.dart';

/// The app as it looks now, with the accent colours under it.
class LookHero extends StatelessWidget {
  const LookHero({super.key});

  @override
  Widget build(BuildContext context) {
    void open() {
      HapticFeedback.lightImpact();
      SettingsSubPage.open(context, SettingsPageId.appearance);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        decoration: BoxDecoration(
          color: SettingsStyle.fill,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(
          children: [
            Semantics(
              container: true,
              button: true,
              label: 'Appearance',
              onTap: open,
              excludeSemantics: true,
              child: PressableScale(
                onTap: open,
                child: const LookMiniature(height: 150),
              ),
            ),
            const SizedBox(height: 4),
            const AccentSwatches(),
          ],
        ),
      ),
    );
  }
}

/// The pages, each with what it is set to now.
class SettingsPageList extends StatelessWidget {
  const SettingsPageList({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.select<MusicProvider,
        ({
          bool offline,
          MusicSource source,
          bool auto,
          bool lowData,
          int wifi,
          bool synced,
          bool moving,
          int downloads,
        })>((p) => (
          offline: p.isOfflineMode,
          source: p.currentMusicSource,
          auto: p.isAutoBitrate,
          lowData: p.isLowDataMode,
          wifi: p.wifiBitrate,
          synced: p.syncedLyricsEnabled,
          moving: p.animatedCanvasEnabled,
          downloads: p.downloads.metadata.length,
        ));

    Widget page(SettingsPageId id, IconData icon, String value) =>
        SettingsNavRow(
          key: ValueKey('page_${id.name}'),
          icon: icon,
          title: id.title,
          value: value,
          onTap: () => SettingsSubPage.open(context, id),
        );

    return SettingsGroup(
      indent: kSettingsIconIndent,
      children: [
        page(
          SettingsPageId.playback,
          Icons.play_circle_outline_rounded,
          state.offline
              ? 'Offline'
              : (state.source == MusicSource.youtube ? 'Stream' : 'Local'),
        ),
        page(
          SettingsPageId.streaming,
          Icons.wifi_rounded,
          state.lowData
              ? 'Low data'
              : (state.auto ? 'Auto' : '${state.wifi} kbps'),
        ),
        page(SettingsPageId.lyrics, Icons.lyrics_outlined,
            state.synced ? 'Synced' : 'Plain'),
        page(SettingsPageId.artwork, Icons.motion_photos_on_outlined,
            state.moving ? 'On' : 'Off'),
        page(SettingsPageId.storage, Icons.download_for_offline_outlined,
            songCount(state.downloads)),
        const _UpdateRow(),
        page(SettingsPageId.about, Icons.info_outline_rounded, ''),
      ],
    );
  }
}

/// Straight to the updater: the installed version, or the one that is waiting.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow();

  @override
  Widget build(BuildContext context) {
    final updates = maybeUpdateService(context);
    Widget row(String value, {UpdateService? waiting}) => SettingsNavRow(
          key: const ValueKey('page_update'),
          icon: Icons.system_update_alt_rounded,
          title: 'Software update',
          value: value,
          valueColor:
              waiting != null ? Theme.of(context).colorScheme.primary : null,
          marker: waiting != null ? const UpdateDot() : null,
          onTap: () => SoftwareUpdateScreen.open(context),
        );

    return FutureBuilder<AppInfo>(
      future: AppPlatform.info(),
      builder: (context, snap) {
        final info = snap.data;
        final installed =
            info != null && info.isKnown ? info.versionName : '';
        if (updates == null) return row(installed);
        return ListenableBuilder(
          listenable: updates,
          builder: (context, _) => updates.hasUpdate
              ? row(updates.release?.version ?? 'New', waiting: updates)
              : row(installed),
        );
      },
    );
  }
}

class SettingsFooter extends StatelessWidget {
  const SettingsFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final small = AppFont.style(
        color: SettingsStyle.secondary,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.4);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.asset(
              'assets/images/app_logo.png',
              height: 36,
              width: 36,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded,
                  color: Colors.white38, size: 28),
            ),
          ),
          const SizedBox(height: 8),
          FutureBuilder<AppInfo>(
            future: AppPlatform.info(),
            builder: (context, snap) {
              final info = snap.data;
              return Text(
                info != null && info.isKnown
                    ? 'Mine Music ${info.versionName}'
                    : 'Mine Music',
                style: small,
              );
            },
          ),
          InkWell(
            onTap: openCredit,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Center(
                widthFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text.rich(
                    const TextSpan(
                      text: 'Made with ❤️ using Flutter by ',
                      children: [
                        TextSpan(
                          text: kCreditName,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                    style: small,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
