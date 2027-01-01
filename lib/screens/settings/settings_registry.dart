// lib/screens/settings/settings_registry.dart
//
// EVERY SETTING, ONCE. A setting is one object: where it lives, what it is
// called, the words that find it, and the row that changes it. The pages are
// built from these and so is search, so search cannot drift from the screen.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../widgets/settings/items/about_items.dart';
import '../../widgets/settings/items/appearance_items.dart';
import '../../widgets/settings/items/artwork_items.dart';
import '../../widgets/settings/items/backup_items.dart';
import '../../widgets/settings/items/lock_screen_items.dart';
import '../../widgets/settings/items/lyrics_items.dart';
import '../../widgets/settings/items/playback_items.dart';
import '../../widgets/settings/items/root_rows.dart';
import '../../widgets/settings/items/storage_items.dart';
import '../../widgets/settings/settings_search.dart';

enum SettingsPageId {
  root('Settings'),
  appearance('Appearance'),
  playback('Playback'),
  streaming('Streaming & data'),
  lyrics('Lyrics'),
  artwork('Artwork & motion'),
  lockScreen('Lock screen'),
  storage('Downloads & storage'),
  about('About');

  const SettingsPageId(this.title);

  final String title;
}

class SettingItem extends SettingsEntry {
  SettingItem(
    String id, {
    required this.page,
    required this.title,
    required List<String> keywords,
    required this.builder,
    this.group = 0,
    this.inline = true,
    this.visible,
  }) : super(id, [
          title,
          if (page != SettingsPageId.root) page.title,
          ...keywords,
        ]);

  final SettingsPageId page;
  final String title;

  /// Rows of one [group] share a surface.
  final int group;

  /// A control that works wherever it is drawn. False: a row that leads
  /// somewhere, so a search result for it goes to its place on its page.
  final bool inline;

  /// Whether the setting applies right now (null: always). Read in build.
  final bool Function(BuildContext context)? visible;

  final Widget Function() builder;
}

bool _glassTheme(BuildContext context) =>
    context.select<ThemeProvider, bool>((t) => t.isGlassmorphism);

bool _materialYou(BuildContext context) =>
    context.select<ThemeProvider, bool>((t) => t.isMaterialYou);

bool _dynamicMaterialYou(BuildContext context) =>
    context.select<ThemeProvider, bool>(
        (t) => t.isMaterialYou && t.isDynamicColorEnabled);

/// The lock screen player is an Android screen.
bool _android(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.android;

/// In the order the pages show them.
final List<SettingItem> settingsRegistry = List<SettingItem>.unmodifiable([
  // ── The first page ────────────────────────────────────────────────────
  SettingItem(
    'account',
    page: SettingsPageId.root,
    title: 'Account',
    keywords: ['sign in', 'google', 'profile', 'channel'],
    inline: false,
    builder: () => const AccountSearchRow(),
  ),
  SettingItem(
    'quick.eq',
    page: SettingsPageId.root,
    title: 'Equalizer',
    keywords: [
      'EQ', 'sound', 'audio', 'bass', 'treble', 'presets', 'preamp',
      'pre-amp', 'headroom', 'loudness boost', 'spatial', 'virtualizer',
      'audiophile', //
    ],
    inline: false,
    builder: () => const EqualizerSearchRow(),
  ),
  SettingItem(
    'playback.transitions',
    page: SettingsPageId.root,
    title: 'Song transitions',
    keywords: [
      'crossfade', 'automix', 'fade', 'gapless', 'blend', 'mix', 'loudness',
      'balance', 'beat', 'tempo', 'bpm', 'level', 'transition', //
    ],
    inline: false,
    builder: () => const TransitionsSearchRow(),
  ),

  // ── Appearance ────────────────────────────────────────────────────────
  SettingItem(
    'prefs.theme',
    page: SettingsPageId.appearance,
    title: 'Theme',
    keywords: ['appearance', 'dark mode', 'accent', 'colour', 'color'],
    builder: () => const ThemeItem(),
  ),
  SettingItem(
    'accent.card',
    page: SettingsPageId.appearance,
    group: 1,
    title: 'Accent colour',
    keywords: ['Accent', 'color', 'swatch', 'album art', 'custom', 'hex'],
    builder: () => const AccentItem(),
  ),
  SettingItem(
    'accent.adaptive',
    page: SettingsPageId.appearance,
    group: 1,
    title: 'Match album art',
    keywords: ['Album-Art Adaptive', 'adaptive', 'accent', 'artwork colour'],
    builder: () => const AdaptiveAccentItem(),
  ),
  SettingItem(
    'prefs.dynamic',
    page: SettingsPageId.appearance,
    group: 2,
    title: 'Dynamic colours',
    keywords: ['Dynamic Colors', 'material you', 'wallpaper'],
    visible: _materialYou,
    builder: () => const DynamicColourItem(),
  ),
  SettingItem(
    'prefs.m3source',
    page: SettingsPageId.appearance,
    group: 2,
    title: 'Colour from',
    keywords: ['wallpaper', 'album art', 'accent', 'material you', 'color'],
    visible: _dynamicMaterialYou,
    builder: () => const M3ColorSourceItem(),
  ),
  SettingItem(
    'prefs.m3mode',
    page: SettingsPageId.appearance,
    group: 2,
    title: 'Theme mode',
    keywords: [
      'light', 'dark', 'black', 'AMOLED', 'OLED', 'pure black', 'system', //
    ],
    visible: _materialYou,
    builder: () => const M3ModeItem(),
  ),
  SettingItem(
    'prefs.amoled',
    page: SettingsPageId.appearance,
    group: 2,
    title: 'Pure black',
    keywords: [
      'AMOLED', 'OLED', 'black', 'true black', 'dark', 'battery',
      'background', //
    ],
    // Material You has Black among its theme modes instead.
    visible: _glassTheme,
    builder: () => const PureBlackItem(),
  ),
  SettingItem(
    'prefs.glass',
    page: SettingsPageId.appearance,
    group: 2,
    title: 'Glass rendering',
    keywords: [
      'glass', 'refraction', 'frosted', 'blur', 'bottom bar',
      'navigation bar', 'mini player', 'pixelated', 'artifacts',
      'performance', //
    ],
    visible: _glassTheme,
    builder: () => const GlassRenderingItem(),
  ),
  SettingItem(
    'prefs.font',
    page: SettingsPageId.appearance,
    group: 3,
    title: 'Font',
    keywords: ['typeface', 'typography', 'Inter', 'Manrope'],
    inline: false,
    builder: () => const FontItem(),
  ),
  SettingItem(
    'prefs.weight',
    page: SettingsPageId.appearance,
    group: 3,
    title: 'Text weight',
    keywords: ['bold', 'bolder', 'lighter', 'font weight'],
    builder: () => const TextWeightItem(),
  ),
  SettingItem(
    'prefs.miniPlayer',
    page: SettingsPageId.appearance,
    group: 4,
    title: 'Mini player',
    keywords: [
      'now playing', 'bottom bar', 'hide', 'only while playing', //
    ],
    builder: () => const MiniPlayerItem(),
  ),
  SettingItem(
    'prefs.moments',
    page: SettingsPageId.appearance,
    group: 5,
    title: 'Seasonal moments',
    keywords: [
      'home', 'festival', 'holiday', 'celebration', 'Diwali', 'Holi',
      'Christmas', 'New Year', 'year in review', 'card', //
    ],
    builder: () => const SeasonalMomentsItem(),
  ),

  // ── Playback ──────────────────────────────────────────────────────────
  SettingItem(
    'playback.autoQueue',
    page: SettingsPageId.playback,
    title: 'Auto queue',
    keywords: ['keep playing', 'queue'],
    builder: () => const AutoQueueItem(),
  ),
  SettingItem(
    'playback.session',
    page: SettingsPageId.playback,
    title: 'Remember what I was playing',
    keywords: [
      'resume', 'restore', 'session', 'last played', 'where I left off',
      'continue', //
    ],
    builder: () => const RememberSessionItem(),
  ),
  SettingItem(
    'playback.offline',
    page: SettingsPageId.playback,
    title: 'Offline mode',
    keywords: ['local', 'downloaded only'],
    builder: () => const OfflineModeItem(),
  ),
  SettingItem(
    'playback.source',
    page: SettingsPageId.playback,
    group: 1,
    title: 'Music source',
    keywords: ['stream', 'local', 'local files', 'youtube'],
    builder: () => const MusicSourceItem(),
  ),

  // ── Streaming & data ──────────────────────────────────────────────────
  SettingItem(
    'data.wifi',
    page: SettingsPageId.streaming,
    title: 'Wi-Fi quality',
    keywords: [
      'wifi', 'wi-fi', 'bitrate', 'kbps', 'streaming quality',
      'audio quality', 'Quality', 'audio', //
    ],
    builder: () => const WifiQualityItem(),
  ),
  SettingItem(
    'playback.cellular',
    page: SettingsPageId.streaming,
    title: 'Cellular quality',
    keywords: ['mobile data', 'stream over mobile data'],
    builder: () => const CellularQualityItem(),
  ),
  SettingItem(
    'playback.lowData',
    page: SettingsPageId.streaming,
    group: 1,
    title: 'Low data mode',
    keywords: ['data saver'],
    builder: () => const LowDataItem(),
  ),
  SettingItem(
    'playback.canvasCellular',
    page: SettingsPageId.streaming,
    group: 1,
    title: 'Animated covers on mobile data',
    keywords: ['Stream Over Mobile Data', 'canvas video', 'cellular'],
    builder: () => const CanvasCellularItem(),
  ),

  // ── Lyrics ────────────────────────────────────────────────────────────
  SettingItem(
    'playback.syncedLyrics',
    page: SettingsPageId.lyrics,
    title: 'Synced lyrics',
    keywords: ['Lyrics', 'time-synced', 'timed lyrics', 'karaoke', 'timing'],
    builder: () => const SyncedLyricsItem(),
  ),
  SettingItem(
    'playback.wordSync',
    page: SettingsPageId.lyrics,
    title: 'Prioritise syllable timing',
    keywords: [
      'Lyrics', 'word sync', 'syllable', 'prioritize syllable lyrics',
      'apple music timings', //
    ],
    builder: () => const SyllableSyncItem(),
  ),
  SettingItem(
    'playback.lyricProviders',
    page: SettingsPageId.lyrics,
    title: 'Lyric providers',
    keywords: ['Lyrics', 'providers', 'lrc', 'source', 'reorder'],
    inline: false,
    builder: () => const LyricProvidersItem(),
  ),
  SettingItem(
    'lyrics.hideOnScroll',
    page: SettingsPageId.lyrics,
    group: 1,
    title: 'Hide controls while scrolling',
    keywords: ['Lyrics', 'lyrics screen', 'full screen', 'hide', 'scroll'],
    builder: () => const LyricsHideOnScrollItem(),
  ),
  SettingItem(
    'lyrics.hideAfter',
    page: SettingsPageId.lyrics,
    group: 1,
    title: 'Hide controls after',
    keywords: ['Lyrics', 'lyrics screen', 'full screen', 'timer', 'idle'],
    builder: () => const LyricsHideAfterItem(),
  ),

  // ── Artwork & motion ──────────────────────────────────────────────────
  SettingItem(
    'playback.canvas',
    page: SettingsPageId.artwork,
    title: 'Animated cover art',
    keywords: ['canvas video'],
    builder: () => const AnimatedCoverItem(),
  ),
  SettingItem(
    'playback.blur',
    page: SettingsPageId.artwork,
    title: 'Full-bleed artwork',
    keywords: ['Animated Cover Art', 'bleed artwork', 'full bleed'],
    builder: () => const FullBleedItem(),
  ),
  SettingItem(
    'artwork.artistPhotos',
    page: SettingsPageId.artwork,
    title: 'Apple Music artist photos',
    keywords: ['artist picture', 'name logo', 'Apple'],
    builder: () => const ArtistPhotosItem(),
  ),

  // ── Lock screen ───────────────────────────────────────────────────────
  SettingItem(
    'lock.player',
    page: SettingsPageId.lockScreen,
    title: 'Lock screen player',
    keywords: [
      'lockscreen', 'wake', 'now playing', 'full screen', 'always on',
      'display over other apps', //
    ],
    visible: _android,
    builder: () => const LockScreenPlayerItem(),
  ),
  SettingItem(
    'lock.paused',
    page: SettingsPageId.lockScreen,
    title: 'Show while paused',
    keywords: ['lockscreen', 'pause'],
    visible: _android,
    builder: () => const LockScreenPausedItem(),
  ),

  // ── Downloads & storage ───────────────────────────────────────────────
  SettingItem(
    'quick.downloads',
    page: SettingsPageId.storage,
    title: 'Downloads',
    keywords: ['offline', 'downloaded songs'],
    inline: false,
    builder: () => const DownloadsItem(),
  ),
  SettingItem(
    'data.cache',
    page: SettingsPageId.storage,
    group: 1,
    title: 'Clear cache',
    keywords: ['storage', 'free up space'],
    inline: false,
    builder: () => const ClearCacheItem(),
  ),
  SettingItem(
    'data.backup',
    page: SettingsPageId.storage,
    group: 2,
    title: 'Backup and restore',
    keywords: [
      'export', 'import', 'save', 'file', 'transfer', 'new phone',
      'playlists', 'liked songs', //
    ],
    inline: false,
    builder: () => const BackupItem(),
  ),

  // ── About ─────────────────────────────────────────────────────────────
  SettingItem(
    'version',
    page: SettingsPageId.about,
    title: 'Version',
    keywords: ['about', 'build'],
    inline: false,
    builder: () => const VersionItem(),
  ),
  SettingItem(
    'about.update',
    page: SettingsPageId.about,
    title: 'Software update',
    keywords: [
      'update', 'updates', 'upgrade', 'new version', 'release', 'OTA',
      'check for updates', 'early builds', 'beta', //
    ],
    inline: false,
    builder: () => const SoftwareUpdateItem(),
  ),
  SettingItem(
    'about.introduction',
    page: SettingsPageId.about,
    title: 'See the introduction again',
    keywords: ['welcome', 'intro', 'tour', 'onboarding', 'first run'],
    inline: false,
    builder: () => const IntroductionItem(),
  ),
  SettingItem(
    'source',
    page: SettingsPageId.about,
    group: 1,
    title: 'Source',
    keywords: ['innertube', 'powered by'],
    inline: false,
    builder: () => const SourceItem(),
  ),
  SettingItem(
    'about.credit',
    page: SettingsPageId.about,
    group: 1,
    title: 'Made by',
    keywords: ['credit', 'author', 'developer', 'KESPREME', 'github'],
    inline: false,
    builder: () => const CreditItem(),
  ),
  SettingItem(
    'about.licences',
    page: SettingsPageId.about,
    group: 1,
    title: 'Licences',
    keywords: ['license', 'licenses', 'open source'],
    inline: false,
    builder: () => const LicencesItem(),
  ),
]);
