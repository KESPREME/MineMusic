// The one place a setting of the registry gets its Material row, by id. A new
// setting with no entry here fails test/m3/m3_settings_test.dart.

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/music_source.dart';
import '../../../presentation/backup/backup_copy.dart';
import '../../../presentation/welcome/welcome_gate.dart';
import '../../../providers/accent_controller.dart';
import '../../../providers/lyrics_hiding.dart';
import '../../../providers/mini_player_visibility.dart';
import '../../../providers/music_provider.dart';
import '../../../providers/theme_provider.dart';
import '../../../screens/settings/settings_registry.dart';
import '../../../screens/song_transitions_screen.dart';
import '../../../screens/software_update_screen.dart' show UpdateEntryPoint;
import '../../../services/app_platform.dart';
import '../../../services/auth_service.dart';
import '../../../services/equalizer_service.dart';
import '../../../services/lock_screen/lock_screen_settings.dart';
import '../../../services/moments/moments_controller.dart';
import '../../../services/session/session_store.dart';
import '../../../widgets/settings/identity_row.dart' show describeIdentity;
import '../../../widgets/settings/items/appearance_items.dart'
    show kMiniPlayerChoices;
import '../../../widgets/settings/items/about_items.dart'
    show kCreditName, openCredit;
import '../../../widgets/settings/items/lyrics_items.dart'
    show lyricsHideAfterLabel;
import '../../../widgets/settings/items/lock_screen_items.dart'
    show kLockScreenAccessRemoved;
import '../../../widgets/settings/items/playback_items.dart' show hourOfData;
import '../../../widgets/settings/items/storage_items.dart' show songCount;
import '../../../widgets/settings/root_tiles.dart' show equalizerState;
import '../../../widgets/settings/storage_card.dart' show StorageMeter;
import '../../../widgets/settings/clear_cache_sheet.dart'
    show kClearCacheDeleted, kClearCacheKept;
import '../../../widgets/themed_downloaded_songs_screen.dart';
import '../../../widgets/themed_settings_screen.dart';
import '../../../widgets/update/update_actions.dart' show maybeUpdateService;
import '../../components/m3_snack.dart';
import '../../components/m3_shaped_art.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_lyrics_order_sheet.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../theme/m3_theme.dart';
import '../more/m3_account_page.dart';
import '../more/m3_equalizer_page.dart';
import '../more/m3_route.dart';
import '../more/m3_transitions_page.dart';
import '../more/m3_update_page.dart';
import 'm3_appearance.dart';
import 'm3_setting_rows.dart';

/// Settings that only change the glass look.
const Set<String> kM3NotOffered = {
  'prefs.amoled',
  'prefs.glass',
  'playback.blur',
};

/// Whether [item] has a row here right now. Call in build.
bool m3Shows(BuildContext context, SettingItem item) {
  // Asked for every item so that each build reads the same providers.
  final visible = item.visible?.call(context) ?? true;
  if (kM3NotOffered.contains(item.id) || !visible) return false;
  if (item.id == 'accent.card' || item.id == 'accent.adaptive') {
    return context.select<ThemeProvider, bool>(
        (t) => t.m3EffectiveSource == M3ColorSource.accent);
  }
  return true;
}

const Widget _chevron = Icon(Icons.chevron_right_rounded);

final Map<String, Widget Function()> kM3SettingRows = {
  'account': () => const M3AccountHero(),
  'quick.eq': () => const _EqualizerRow(),
  'playback.transitions': () => const _TransitionsRow(),
  'prefs.theme': () => const M3ThemeChoice(),
  'accent.card': () => const M3AccentItem(),
  'accent.adaptive': () => const _AdaptiveAccent(),
  'prefs.dynamic': () => const _DynamicColour(),
  'prefs.m3source': () => const _ColorSource(),
  'prefs.m3mode': () => const _ThemeMode(),
  'prefs.font': () => const M3FontItem(),
  'prefs.weight': () => const _TextWeight(),
  'prefs.miniPlayer': () => ListenableBuilder(
        listenable: MiniPlayerVisibility.instance,
        builder: (context, _) => M3SettingBlock(
          title: 'Mini player',
          detail: 'The bar with the playing song. Swipe it down to put it away',
          child: M3Choice<MiniPlayerMode>(
            selected: MiniPlayerVisibility.instance.mode,
            options: kMiniPlayerChoices,
            onChanged: MiniPlayerVisibility.instance.setMode,
          ),
        ),
      ),
  'prefs.moments': () => ListenableBuilder(
        listenable: MomentsController.instance,
        builder: (context, _) => M3SettingSwitch(
          title: 'Seasonal moments',
          subtitle: 'A small card on Home for festivals and your year',
          value: MomentsController.instance.enabled,
          onChanged: MomentsController.instance.setEnabled,
        ),
      ),
  'playback.autoQueue': () => _switch(
        'Auto queue',
        'Keeps playing similar songs when the queue ends',
        (p) => p.isAutoQueueEnabled,
        (p, v) => p.setAutoQueueEnabled(v),
      ),
  'playback.session': () => const _RememberSession(),
  'playback.offline': () => _switch(
        'Offline mode',
        'Plays only downloaded songs',
        (p) => p.isOfflineMode,
        (p, v) => p.toggleOfflineMode(),
      ),
  'playback.source': () => const _MusicSource(),
  'data.wifi': () => const _Quality(wifi: true),
  'playback.cellular': () => const _Quality(wifi: false),
  'playback.lowData': () => _switch(
        'Low data mode',
        'Streams at a lower quality to save data',
        (p) => p.isLowDataMode,
        (p, v) => p.toggleLowDataMode(),
      ),
  'playback.canvasCellular': () => _switch(
        'Animated covers on mobile data',
        'Loads video covers over a cellular connection',
        (p) => p.canvasOverCellular,
        (p, v) => p.setCanvasOverCellular(v),
      ),
  'playback.syncedLyrics': () => _switch(
        'Synced lyrics',
        'The words follow the song as it plays',
        (p) => p.syncedLyricsEnabled,
        (p, v) => p.setSyncedLyricsEnabled(v),
      ),
  'playback.wordSync': () => _switch(
        'Prioritise syllable timing',
        'Keeps looking for word-by-word timing, '
            'so the first line can arrive later',
        (p) => p.prioritizeSyllableSync,
        (p, v) => p.setPrioritizeSyllableSync(v),
      ),
  'playback.lyricProviders': () => Builder(
        builder: (context) => M3SettingRow(
          title: 'Lyric providers',
          subtitle: 'Which sources are asked, and in what order',
          trailing: _chevron,
          onTap: () => openM3LyricsOrder(context),
        ),
      ),
  'lyrics.hideOnScroll': () => ListenableBuilder(
        listenable: LyricsHiding.instance,
        builder: (context, _) => M3SettingSwitch(
          title: 'Hide controls while scrolling',
          subtitle: 'On the lyrics screen',
          value: LyricsHiding.instance.onScroll,
          onChanged: LyricsHiding.instance.setOnScroll,
        ),
      ),
  'lyrics.hideAfter': () => ListenableBuilder(
        listenable: LyricsHiding.instance,
        builder: (context, _) => M3SettingBlock(
          title: 'Hide controls after',
          detail: 'On the lyrics screen, when nothing is touched',
          child: M3Choice<int>(
            selected: LyricsHiding.instance.seconds,
            options: [
              for (final s in LyricsHiding.choices)
                (s, lyricsHideAfterLabel(s)),
            ],
            onChanged: LyricsHiding.instance.setSeconds,
          ),
        ),
      ),
  'playback.canvas': () => _switch(
        'Animated cover art',
        'Plays a looping video cover when a song has one',
        (p) => p.animatedCanvasEnabled,
        (p, v) => p.setAnimatedCanvasEnabled(v),
      ),
  'artwork.artistPhotos': () => _switch(
        'Apple Music artist photos',
        "Looks up the artist's name on Apple's public pages",
        (p) => p.artistPhotosFromApple,
        (p, v) => p.setArtistPhotosFromApple(v),
      ),
  'lock.player': () => const _LockScreen(paused: false),
  'lock.paused': () => const _LockScreen(paused: true),
  'quick.downloads': () => const _Downloads(),
  'data.cache': () => const _ClearCache(),
  'data.backup': () => Builder(
        builder: (context) => M3SettingRow(
          title: kBackupTitle,
          subtitle: kBackupRowDetail,
          trailing: _chevron,
          onTap: () => m3Push(context, const ThemedBackupScreen()),
        ),
      ),
  'version': () => const _Version(),
  'about.update': () => const _SoftwareUpdate(),
  'about.introduction': () => const _Introduction(),
  'source': () => const M3SettingRow(title: 'Source', value: 'InnerTube'),
  'about.credit': () => const M3SettingRow(
        title: 'Made by',
        value: kCreditName,
        trailing: Icon(Icons.open_in_new_rounded),
        onTap: openCredit,
      ),
  'about.licences': () => Builder(
        builder: (context) => M3SettingRow(
          title: 'Licences',
          trailing: _chevron,
          onTap: () => showLicensePage(
              context: context, applicationName: 'Mine Music'),
        ),
      ),
};

Widget _switch(
  String title,
  String subtitle,
  bool Function(MusicProvider) read,
  void Function(MusicProvider, bool) write,
) =>
    Builder(
      builder: (context) => M3SettingSwitch(
        title: title,
        subtitle: subtitle,
        value: context.select<MusicProvider, bool>(read),
        onChanged: (v) => write(context.read<MusicProvider>(), v),
      ),
    );

/// The account on top of the first page: a row like the others, filled so that
/// it is found first.
class M3AccountHero extends StatelessWidget {
  const M3AccountHero({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final who = describeIdentity(auth);
    final scheme = Theme.of(context).colorScheme;
    final photo = who.photo;
    return M3SettingRow(
      color: scheme.primaryContainer,
      ink: scheme.onPrimaryContainer,
      leading: M3ShapedArt(
        image: photo == null ? null : m3CoverProvider(photo),
        shape: M3Shapes.cookie9Sided,
        size: 40,
      ),
      title: who.name,
      // Short enough for one line, so that the row stays two lines high.
      subtitle: !auth.isLoggedIn
          ? 'Your library and likes'
          : auth.accounts.length > 1
              ? '${auth.accounts.length} accounts, signed in'
              : who.status,
      onTap: () => openM3Account(context),
    );
  }
}
class _EqualizerRow extends StatelessWidget {
  const _EqualizerRow();

  @override
  Widget build(BuildContext context) {
    final eq = EqualizerService();
    return ListenableBuilder(
      listenable: eq,
      builder: (context, _) => M3SettingRow(
        leading: const M3TonalIcon(Icons.equalizer_rounded),
        title: 'Equalizer',
        value: equalizerState(eq),
        trailing: _chevron,
        onTap: () => m3Push(context, const M3EqualizerPage()),
      ),
    );
  }
}

class _TransitionsRow extends StatelessWidget {
  const _TransitionsRow();

  @override
  Widget build(BuildContext context) {
    final settings = context.read<MusicProvider>().transitionSettings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => M3SettingRow(
        leading: const M3TonalIcon(Icons.compare_arrows_rounded, tone: 2),
        title: 'Song transitions',
        value: SongTransitionsScreen.summary(settings),
        trailing: _chevron,
        onTap: () => m3Push(context, const M3TransitionsPage()),
      ),
    );
  }
}

class _AdaptiveAccent extends StatelessWidget {
  const _AdaptiveAccent();

  @override
  Widget build(BuildContext context) => M3SettingSwitch(
        title: 'Match album art',
        subtitle: "The accent follows the playing song's artwork",
        value:
            context.select<AccentController, bool>((c) => c.isAlbumAdaptive),
        onChanged: context.read<AccentController>().setAlbumAdaptive,
      );
}

class _DynamicColour extends StatelessWidget {
  const _DynamicColour();

  @override
  Widget build(BuildContext context) => M3SettingSwitch(
        title: 'Dynamic colours',
        subtitle: 'Off uses the accent colour everywhere',
        value: context
            .select<ThemeProvider, bool>((t) => t.isDynamicColorEnabled),
        onChanged: context.read<ThemeProvider>().setDynamicColorEnabled,
      );
}

class _ColorSource extends StatelessWidget {
  const _ColorSource();

  @override
  Widget build(BuildContext context) {
    final (chosen, hasWallpaper) = context
        .select<ThemeProvider, (M3ColorSource, bool)>(
            (t) => (t.m3ColorSource, t.systemPalette != null));
    return M3SettingBlock(
      title: 'Colour from',
      detail: switch (chosen) {
        M3ColorSource.wallpaper => hasWallpaper
            ? 'Your wallpaper'
            : 'No wallpaper colours on this phone, a default is used',
        M3ColorSource.albumArt => "The playing song's cover",
        M3ColorSource.accent => 'The accent colour',
      },
      child: M3Choice<M3ColorSource>(
        selected: chosen,
        options: const [
          (M3ColorSource.wallpaper, 'Wallpaper'),
          (M3ColorSource.albumArt, 'Album art'),
          (M3ColorSource.accent, 'Accent'),
        ],
        onChanged: context.read<ThemeProvider>().setM3ColorSource,
      ),
    );
  }
}

class _ThemeMode extends StatelessWidget {
  const _ThemeMode();

  @override
  Widget build(BuildContext context) {
    final chosen =
        context.select<ThemeProvider, M3Appearance>((t) => t.m3Appearance);
    return M3SettingBlock(
      title: 'Theme mode',
      // Only what changes the screen is offered (see [kM3LightReady]).
      child: M3Choice<M3Appearance>(
        selected: kM3LightReady || chosen == M3Appearance.black
            ? chosen
            : M3Appearance.dark,
        options: const [
          if (kM3LightReady) (M3Appearance.system, 'System'),
          if (kM3LightReady) (M3Appearance.light, 'Light'),
          (M3Appearance.dark, 'Dark'),
          (M3Appearance.black, 'Black'),
        ],
        onChanged: context.read<ThemeProvider>().setM3Appearance,
      ),
    );
  }
}

class _TextWeight extends StatelessWidget {
  const _TextWeight();

  @override
  Widget build(BuildContext context) => M3SettingBlock(
        title: 'Text weight',
        child: M3Choice<int>(
          selected:
              context.select<ThemeProvider, int>((t) => t.fontWeightDelta),
          options: [
            for (final d in const [-1, 0, 1]) (d, m3WeightLabel(d)),
          ],
          onChanged: context.read<ThemeProvider>().setFontWeightDelta,
        ),
      );
}

class _RememberSession extends StatefulWidget {
  const _RememberSession();

  @override
  State<_RememberSession> createState() => _RememberSessionState();
}

class _RememberSessionState extends State<_RememberSession> {
  bool _on = SessionStore.instance.restoreEnabled;

  @override
  Widget build(BuildContext context) => M3SettingSwitch(
        title: 'Remember what I was playing',
        subtitle: _on
            ? 'Reopens on the same song, queue and moment, paused'
            : 'Starts fresh every time',
        value: _on,
        onChanged: (v) async {
          setState(() => _on = v);
          await SessionStore.instance.setRestoreEnabled(v);
        },
      );
}

class _MusicSource extends StatelessWidget {
  const _MusicSource();

  @override
  Widget build(BuildContext context) {
    final source = context
        .select<MusicProvider, MusicSource>((p) => p.currentMusicSource);
    return M3SettingBlock(
      title: 'Music source',
      detail: source == MusicSource.youtube
          ? 'Streaming from YouTube Music'
          : 'Playing the files on this phone',
      child: M3Choice<MusicSource>(
        selected: source,
        options: const [
          (MusicSource.youtube, 'Stream'),
          (MusicSource.local, 'Local'),
        ],
        onChanged: context.read<MusicProvider>().setMusicSource,
      ),
    );
  }
}

/// Auto or a bitrate: more than four choices, so a sheet.
class _Quality extends StatelessWidget {
  const _Quality({required this.wifi});

  final bool wifi;

  @override
  Widget build(BuildContext context) {
    final (current, auto) = context.select<MusicProvider, (int, bool)>((p) =>
        (wifi ? p.wifiBitrate : p.cellularBitrate, p.isAutoBitrate));
    final title = wifi ? 'Wi-Fi quality' : 'Cellular quality';
    final options = wifi ? const [64, 128, 256, 320] : const [32, 64, 128];
    return M3SettingRow(
      title: title,
      value: auto
          ? 'Auto · follows your connection, ${hourOfData(current)} right now'
          : '$current kbps · ${hourOfData(current)}',
      trailing: _chevron,
      onTap: () {
        final music = context.read<MusicProvider>();
        openM3Sheet<void>(
          context,
          label: title,
          builder: (sheet, scroll) {
            M3SheetRow row(String label, bool on, VoidCallback pick,
                    [String? detail]) =>
                M3SheetRow(
                  label: label,
                  subtitle: detail,
                  active: on,
                  trailing: on ? const Icon(Icons.check_rounded) : null,
                  onTap: () {
                    pick();
                    Navigator.pop(sheet);
                  },
                );
            return M3SheetScroll(controller: scroll, children: [
              M3SheetHeading(title),
              M3SheetGroup(children: [
                row('Auto', auto, () => music.setAutoBitrate(true),
                    'Follows your connection'),
                for (final b in options)
                  row(
                    '$b kbps',
                    !auto && b == current,
                    () => wifi
                        ? music.setWifiBitrate(b)
                        : music.setCellularBitrate(b),
                    hourOfData(b),
                  ),
              ]),
            ]);
          },
        );
      },
    );
  }
}

class _LockScreen extends StatefulWidget {
  const _LockScreen({required this.paused});

  final bool paused;

  @override
  State<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<_LockScreen> {
  final LockScreenSettings _settings = LockScreenSettings.instance;

  @override
  void initState() {
    super.initState();
    _settings.load();
  }

  Future<void> _set(bool on) async {
    if (!on) return _settings.turnOff();
    final needsAccess = await _settings.turnOn();
    if (!needsAccess || !mounted) return;
    final go = await m3Confirm(
      context,
      icon: Icons.layers_outlined,
      title: 'One permission first',
      message: 'Display over other apps: Android only lets an app open a '
          'screen from the background with this. Mine Music uses it for this '
          'player and draws nothing over other apps.\n\n'
          'On a locked phone the cover, song and lyrics can be seen and the '
          "player's buttons work. Your PIN and fingerprint still guard "
          'everything else.',
      action: 'Open settings',
    );
    if (!go) return;
    if (!await _settings.openAccessPage() && mounted) {
      showM3Snack(context,
          message: 'Allow \u201cDisplay over other apps\u201d for Mine Music '
              'in Android\u2019s settings');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _settings,
        builder: (context, _) => widget.paused
            ? M3SettingSwitch(
                title: 'Show while paused',
                subtitle: 'The player also appears when a song is paused',
                value: _settings.showWhilePaused,
                onChanged: _settings.setShowWhilePaused,
              )
            : M3SettingSwitch(
                title: 'Lock screen player',
                subtitle: _settings.accessRemoved
                    ? kLockScreenAccessRemoved
                    : 'A full-screen player when you wake the phone while '
                        'music plays',
                value: _settings.enabled,
                onChanged: _set,
              ),
      );
}

/// Whether the lock screen player is on, for the first page.
class M3LockScreenState extends StatefulWidget {
  const M3LockScreenState({super.key, required this.builder});

  final Widget Function(String value) builder;

  @override
  State<M3LockScreenState> createState() => _M3LockScreenStateState();
}

class _M3LockScreenStateState extends State<M3LockScreenState> {
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.android) {
      LockScreenSettings.instance.load();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LockScreenSettings.instance,
        builder: (context, _) => widget
            .builder(LockScreenSettings.instance.enabled ? 'On' : 'Off'),
      );
}

class _Downloads extends StatelessWidget {
  const _Downloads();

  @override
  Widget build(BuildContext context) => M3SettingRow(
        title: 'Downloads',
        value: songCount(context
            .select<MusicProvider, int>((p) => p.downloads.metadata.length)),
        trailing: _chevron,
        onTap: () => m3Push(context, const ThemedDownloadedSongsScreen()),
      );
}

class _ClearCache extends StatelessWidget {
  const _ClearCache();

  @override
  Widget build(BuildContext context) => M3SettingRow(
        title: 'Clear cache',
        subtitle: 'Saved lyrics and song lists. Downloads stay.',
        onTap: () async {
          final music = context.read<MusicProvider>();
          final yes = await m3Confirm(
            context,
            icon: Icons.delete_outline_rounded,
            title: 'Clear cache?',
            message:
                'Deleted: $kClearCacheDeleted\n\nKept: $kClearCacheKept',
            action: 'Clear cache',
          );
          if (!yes) return;
          await music.clearAllCaches();
          await StorageMeter.instance.refresh();
          if (context.mounted) showM3Snack(context, message: 'Cache cleared');
        },
      );
}

class _Introduction extends StatelessWidget {
  const _Introduction();

  @override
  Widget build(BuildContext context) => M3SettingRow(
        title: 'See the introduction again',
        trailing: _chevron,
        onTap: () => WelcomeGate.maybeOf(context)?.replay(),
      );
}

class _Version extends StatefulWidget {
  const _Version();

  @override
  State<_Version> createState() => _VersionState();
}

class _VersionState extends State<_Version> {
  late final Future<AppInfo> _info = AppPlatform.info();

  @override
  Widget build(BuildContext context) => FutureBuilder<AppInfo>(
        future: _info,
        builder: (context, snap) {
          final info = snap.data;
          return M3SettingRow(
            title: 'Version',
            value: info != null && info.isKnown
                ? '${info.versionName} (${info.versionCode})'
                : 'Mine Music',
          );
        },
      );
}

class _SoftwareUpdate extends StatelessWidget {
  const _SoftwareUpdate();

  @override
  Widget build(BuildContext context) {
    final updates = maybeUpdateService(context);
    Widget row(String subtitle, bool waiting) => M3SettingRow(
          title: 'Software update',
          subtitle: subtitle,
          trailing: waiting ? const M3UpdateDot() : _chevron,
          onTap: () => m3Push(context, const M3UpdatePage()),
        );
    if (updates == null) return row('Check for updates', false);
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => row(
        UpdateEntryPoint.subtitle(updates, DateTime.now()),
        updates.hasUpdate,
      ),
    );
  }
}

/// Says an update is waiting.
class M3UpdateDot extends StatelessWidget {
  const M3UpdateDot({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Update waiting',
        child: Container(
          key: const ValueKey('update_dot'),
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      );
}
