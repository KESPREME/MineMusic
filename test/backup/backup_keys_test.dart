// Every preferences key in lib/ is either in the backup's allow list or in its
// deny list. A new key fails here until someone says which.

import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/backup/backup_keys.dart';

/// Keys that are worked out at run time. The constant or function behind each is
/// read by the scan below; a new expression has to be added here knowingly.
const _computed = {
  'lib/m3/pages/library/m3_playlists_page.dart': {'key'},
  'lib/presentation/home/home_view_mode.dart': {'section.storageKey'},
  'lib/providers/music_provider.dart': {'key', '_picksKey'},
  'lib/providers/theme_provider.dart': {'key'},
  'lib/providers/stored_list.dart': {'key', 'copyKey'},
  'lib/services/explore/explore_memory.dart': {'keyFor(identity)'},
  'lib/services/home/ytm_home_source.dart': {
    'memoryKeyFor(_identityTag())',
    'key',
    'memoryKeyFor(identity)',
  },
  'lib/services/lock_screen/lock_screen_settings.dart': {'key'},
  'lib/services/update/update_service.dart': {'key'},
  'lib/services/auth_service.dart': {'key'},
};

void main() {
  final files = {
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart')))
      f.path.replaceAll(r'\', '/'): f
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n'),
  };
  // The backup's own code moves values by the key it was given.
  files.removeWhere((path, _) => path.startsWith('lib/services/backup/'));

  final withPrefs = {
    for (final e in files.entries)
      if (e.value.contains('SharedPreferences')) e.key: e.value,
  };

  final constant = RegExp(
      r"\bconst\s+(?:String\s+)?([A-Za-z_]\w*)\s*=\s*'([^'\n]*)'");
  final keyName = RegExp('key|pref', caseSensitive: false);
  final keyFunction = RegExp(
      r"\b(\w*[Kk]ey\w*)(?:\([^)\n]*\))?\s*=>\s*'([^'\n]*)'");
  final call = RegExp(
      r'\.(?:get|set)(?:String|Bool|Int|Double|StringList)\(\s*'
      r"('[^'\n]*'|[A-Za-z_][\w.]*(?:\((?:[^()]|\([^()]*\))*\))?)\s*[,)]");

  /// Every constant in a file that handles preferences, by name.
  final constants = <String, Set<String>>{};
  final keys = <String, String>{};
  for (final e in withPrefs.entries) {
    for (final m in constant.allMatches(e.value)) {
      constants.putIfAbsent(m[1]!, () => {}).add(m[2]!);
      if (keyName.hasMatch(m[1]!)) keys[m[2]!] = e.key;
    }
    // StoredList(key: 'likedSongs').
    for (final m in RegExp(r"\bkey:\s*'([^'\n]*)'").allMatches(e.value)) {
      keys[m[1]!] = e.key;
    }
    for (final m in keyFunction.allMatches(e.value)) {
      keys[m[2]!] = e.key;
    }
    // A class of key names (UpdatePrefs), whatever its constants are called.
    for (final c
        in RegExp(r'class \w*Prefs \{([^}]*)\}').allMatches(e.value)) {
      for (final m in constant.allMatches(c[1]!)) {
        keys[m[2]!] = e.key;
      }
    }
  }

  final unknownExpressions = <String>[];
  for (final e in withPrefs.entries) {
    for (final m in call.allMatches(e.value)) {
      final arg = m[1]!;
      if (arg.startsWith("'")) {
        keys[arg.substring(1, arg.length - 1)] = e.key;
        continue;
      }
      final values = constants[arg.split('.').last];
      if (values != null && !arg.contains('(')) {
        for (final v in values) {
          keys[v] = e.key;
        }
      } else if (!(_computed[e.key]?.contains(arg) ?? false)) {
        unknownExpressions.add('${e.key}: $arg');
      }
    }
  }

  /// The fixed part of a key: 'home_view_$name' is the prefix 'home_view_', and
  /// '${_memoryPrefix}_v2_$identity' starts with that constant's value. Null
  /// for a copy's key, which the suffix rule covers.
  String? fixed(String key, String path) {
    final lead = RegExp(r'^\$\{?(\w+)\}?').firstMatch(key);
    if (lead != null) {
      // Its own file's constant: two files may use one name.
      final value = constant
              .allMatches(files[path]!)
              .where((m) => m[1] == lead[1])
              .firstOrNull?[2] ??
          constants[lead[1]]?.singleOrNull;
      if (value == null) {
        return key.endsWith(kUnreadableSuffix) ? null : key;
      }
      key = value + key.substring(lead.end);
    }
    final at = key.indexOf(r'$');
    return at < 0 ? key : key.substring(0, at);
  }

  test('the scan sees the keys', () {
    expect(keys.length, greaterThan(70));
    expect(
        keys.keys,
        containsAll([
          'likedSongs',
          'userPlaylists',
          'app_theme_mode',
          'update_channel',
          'youtube_cookies',
          'playback_visitor_id',
          'wifiBitrate',
          'transitions_enabled',
        ]));
  });

  test('no key is reached through an expression nobody has looked at', () {
    expect(unknownExpressions, isEmpty);
  });

  test('every key is allowed or denied, and not both', () {
    final neither = <String>[];
    final both = <String>[];
    for (final e in keys.entries) {
      final key = fixed(e.key, e.value);
      if (key == null) continue;
      final allowed = kBackupAllowed.any((k) => k.matches(key));
      final denied = backupDenialFor(key) != null;
      if (!allowed && !denied) neither.add('${e.value}: $key');
      if (allowed && denied) both.add('${e.value}: $key');
    }
    expect(neither, isEmpty,
        reason: 'add these to lib/services/backup/backup_keys.dart');
    expect(both, isEmpty);
  });

  test('Home caches are always denied, including personalized picks', () {
    for (final key in [
      'home_section_memory_v3_profile',
      'home_feed_snapshot_v7_profile_primary_en',
      'home_feed_snapshot_picks_v2_profile_en',
    ]) {
      expect(backupDenialFor(key), isNotNull, reason: key);
      expect(backupKeyFor(key), isNull, reason: key);
    }
  });

  test('a key nobody listed is not allowed', () {
    expect(backupKeyFor('something_new'), isNull);
    expect(backupDenialFor('something_new'), isNull);
  });

  test('sign-in, visitor and session keys can never be in a file', () {
    for (final key in [
      'youtube_cookies',
      'youtube_account_sessions_v2',
      'active_google_account_id_v2',
      'active_youtube_profile_id_v2',
      'playback_visitor_id',
      'accounts',
      'explore_shown_v1:12345',
      'home_section_memory_v2_12345',
      'home_feed_snapshot_v6_youtube_en',
      'home_section_memory_v3_12345',
      'home_feed_snapshot_v7_anon_primary_en',
      'home_feed_snapshot_picks_v2_anon_en',
      'session_v1_core',
      'downloadedTracks',
      'welcome_v1',
      'moments_dismissed',
      'likedSongs_unreadable',
      'replay_archive_v1_unreadable',
    ]) {
      expect(backupKeyFor(key), isNull, reason: key);
    }
    expect(backupKeyFor('replay_archive_v1'), isNotNull);
    expect(backupKeyFor('moments_enabled'), isNotNull);
  });
}
