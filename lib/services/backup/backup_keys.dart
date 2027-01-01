// What goes in a backup file, and what never does.
//
// EVERY preferences key of the app is named here once: either in the allow list
// (with its category, type and merge rule) or in the deny list (with why not).
// test/backup/backup_keys_test.dart reads lib/ and fails on a key that is in
// neither, so a new one cannot slip in either way unnoticed.
//
// Nothing outside [kBackupAllowed] is ever read into a file or written from one.

/// What a listener would call it.
enum BackupCategory { library, listening, settings }

/// The preferences type, which a file has to match.
enum BackupType { text, flag, whole, decimal, textList }

/// How "Add to what is here" joins this phone's value with the file's.
enum BackupMerge {
  /// This phone's value stands; the file's is used where there is none.
  keepHere,
  songs,
  history,
  playlists,
  latestTimes,
  listeningLog,
  yearTotals,
  legacyMinutes,
}

/// What a text value holds, checked before anything is restored.
enum BackupShape { plain, jsonList, jsonMap }

class BackupKey {
  const BackupKey(
    this.name,
    this.category,
    this.type, {
    this.merge = BackupMerge.keepHere,
    this.shape = BackupShape.plain,
    this.prefix = false,
  });

  final String name;
  final BackupCategory category;
  final BackupType type;
  final BackupMerge merge;
  final BackupShape shape;

  /// Every key starting with [name].
  final bool prefix;

  bool matches(String key) => prefix ? key.startsWith(name) : key == name;
}

const _library = BackupCategory.library;
const _listening = BackupCategory.listening;
const _settings = BackupCategory.settings;
const _text = BackupType.text;
const _flag = BackupType.flag;
const _whole = BackupType.whole;
const _list = BackupType.textList;

/// Playlists, liked songs, history, pins and shelf choices. (A playlist's pin is
/// inside the playlist; its picked cover travels with the file.)
const List<BackupKey> libraryBackupKeys = [
  BackupKey('userPlaylists', _library, _text,
      merge: BackupMerge.playlists, shape: BackupShape.jsonList),
  BackupKey('likedSongs', _library, _text,
      merge: BackupMerge.songs, shape: BackupShape.jsonList),
  BackupKey('recentlyPlayed', _library, _text,
      merge: BackupMerge.history, shape: BackupShape.jsonList),
  BackupKey('playlist_last_played_v1', _library, _text,
      merge: BackupMerge.latestTimes, shape: BackupShape.jsonMap),
  BackupKey('liked_sort_v1', _library, _text),
  BackupKey('playlists_sort_v1', _library, _text),
  BackupKey('playlists_view_v1', _library, _text),
  BackupKey('m3_library_view', _library, _text),
  BackupKey('m3_quick_picks_cards', _library, _flag),
  BackupKey('home_view_', _library, _text, prefix: true),
];

/// The Replay play log.
const List<BackupKey> listeningBackupKeys = [
  BackupKey('listening_log_v1', _listening, _text,
      merge: BackupMerge.listeningLog, shape: BackupShape.jsonMap),
  BackupKey('listening_stats_v1', _listening, _text,
      merge: BackupMerge.legacyMinutes, shape: BackupShape.jsonMap),
];

/// REGISTRATION POINT for the per-year Replay archive
/// (services/replay/replay_archive.dart, `ReplayArchive.storageKey`). If its key
/// or stored shape changes, change it here and in backup_merge.dart, which
/// joins it together with the log so that no play is counted twice.
const List<BackupKey> replayArchiveBackupKeys = [
  BackupKey('replay_archive_v1', _listening, _text,
      merge: BackupMerge.yearTotals, shape: BackupShape.jsonMap),
];

const List<BackupKey> settingsBackupKeys = [
  // Appearance.
  BackupKey('app_theme_mode', _settings, _whole),
  BackupKey('dynamic_color_enabled', _settings, _flag),
  BackupKey('amoled_black_enabled', _settings, _flag),
  BackupKey('font_family', _settings, _text),
  BackupKey('font_weight_delta', _settings, _whole),
  BackupKey('glass_rendering', _settings, _text),
  BackupKey('m3_appearance', _settings, _text),
  BackupKey('m3_color_source', _settings, _text),
  BackupKey('accent_preset', _settings, _text),
  BackupKey('accent_custom_hex', _settings, _text),
  BackupKey('accent_album_adaptive', _settings, _flag),
  BackupKey('mini_player_mode', _settings, _text),
  // Playback and data.
  BackupKey('wifiBitrate', _settings, _whole),
  BackupKey('cellularBitrate', _settings, _whole),
  BackupKey('isAutoBitrate', _settings, _flag),
  BackupKey('lowDataMode', _settings, _flag),
  BackupKey('autoQueueEnabled', _settings, _flag),
  BackupKey('autoplayEnabled', _settings, _flag),
  BackupKey('repeatMode', _settings, _whole),
  BackupKey('lofiEnabled', _settings, _flag),
  BackupKey('localSortCriteria', _settings, _whole),
  BackupKey('session_restore_enabled', _settings, _flag),
  // Artwork, lock screen.
  BackupKey('animated_canvas', _settings, _flag),
  BackupKey('canvas_over_cellular', _settings, _flag),
  BackupKey('full_bleed_artwork', _settings, _flag),
  BackupKey('apple_artist_photos', _settings, _flag),
  BackupKey('lock_screen_show_paused', _settings, _flag),
  // Lyrics.
  BackupKey('synced_lyrics', _settings, _flag),
  BackupKey('prioritize_syllable_sync_v2', _settings, _flag),
  BackupKey('lyrics_providers_order', _settings, _list),
  BackupKey('lyrics_providers_enabled', _settings, _list),
  BackupKey('translation_language', _settings, _text),
  BackupKey('lyrics_hide_on_scroll', _settings, _flag),
  BackupKey('lyrics_hide_after_seconds', _settings, _whole),
  // Equalizer: per kind of output (speaker, wired, Bluetooth), no device names.
  BackupKey('eq_state_v2', _settings, _text, shape: BackupShape.jsonMap),
  BackupKey('eq_enabled', _settings, _flag),
  BackupKey('eq_preset', _settings, _text),
  BackupKey('eq_custom_gains', _settings, _list),
  // Song transitions.
  BackupKey('transitions_enabled', _settings, _flag),
  BackupKey('transitions_style', _settings, _text),
  BackupKey('crossfade_seconds', _settings, _whole),
  BackupKey('transitions_crossfade_albums', _settings, _flag),
  BackupKey('transitions_match_tempo', _settings, _flag),
  BackupKey('transitions_level_matching', _settings, _flag),
  BackupKey('transitions_sleep_fade', _settings, _flag),
  BackupKey('skip_silence', _settings, _flag),
  BackupKey('transitions_analyze_cellular', _settings, _flag),
  BackupKey('transitions_tip_seen', _settings, _flag),
  // Updates, cards.
  BackupKey('update_auto_check', _settings, _flag),
  BackupKey('update_channel', _settings, _text),
  BackupKey('m3_home_sign_in_dismissed', _settings, _flag),
  // The Seasonal moments switch. Which cards were put away stays on the phone.
  BackupKey('moments_enabled', _settings, _flag),
];

const List<BackupKey> kBackupAllowed = [
  ...libraryBackupKeys,
  ...listeningBackupKeys,
  ...replayArchiveBackupKeys,
  ...settingsBackupKeys,
];

/// The allow list entry for [key]; null when it may not be in a file.
BackupKey? backupKeyFor(String key) {
  if (backupDenialFor(key) != null) return null;
  for (final k in kBackupAllowed) {
    if (k.matches(key)) return k;
  }
  return null;
}

const _signIn = 'sign-in data';
const _account = 'keyed by account id';
const _feed = 'feed snapshot or cache';
const _session = 'queue and position';
const _phone = 'about this phone as it is now';
const _download = 'download records: the songs are not in the file';
const _updater = 'what the updater did on this phone';

/// Never in a file.
const Map<String, String> kBackupDenied = {
  'youtube_cookies': _signIn,
  'youtube_account_sessions_v2': _signIn,
  'active_google_account_id_v2': _signIn,
  'active_youtube_profile_id_v2': _signIn,
  'accounts': 'secure storage key of the sign-in',
  'paxsenix_api_key': 'secure storage key of a removed source',
  'playback_visitor_id': 'visitor id',
  'lyrics_removed_key_deleted': 'one-off clean-up mark',
  'recently_shown_track_ids': _feed,
  'recommendation_profile':
      'learned from a database that is not in the file; rebuilt by listening',
  'recent_search_entries': 'what was typed into search',
  'recent_searches': 'what was typed into search',
  'shuffleEnabled': _session,
  'musicSource': _phone,
  'offlineMode': _phone,
  'userManuallySetOffline': _phone,
  'lock_screen_player': 'needs a permission given on each phone',
  'downloadedTracks': _download,
  'downloadQueue': _download,
  'update_last_check_ms': _updater,
  'update_etag': _updater,
  'move_offered': _updater,
  'update_cached_release': _updater,
  'update_skipped_version': _updater,
  'update_prompted_version': _updater,
  'update_last_run_version': _updater,
  'update_retry_after_ms': _updater,
  'welcome_v1': 'whether this install has seen the introduction',
  'moments_dismissed': 'which cards were put away on this phone',
  'replay_year_ready': 'worked out from the year totals',
};

const Map<String, String> kBackupDeniedPrefixes = {
  'explore_shown_v1': _account,
  'home_section_memory': _account,
  'home_feed_snapshot': _feed,
  'session_v1_': _session,
};

/// Copies of stored text that could not be read.
const String kUnreadableSuffix = '_unreadable';

/// Why [key] may not be in a file; null when the deny list does not name it.
String? backupDenialFor(String key) {
  if (key.endsWith(kUnreadableSuffix)) return 'an unreadable copy';
  final exact = kBackupDenied[key];
  if (exact != null) return exact;
  for (final e in kBackupDeniedPrefixes.entries) {
    if (key.startsWith(e.key)) return e.value;
  }
  return null;
}
