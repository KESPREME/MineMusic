import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The songs Explore has shown lately, kept between launches so that they stay
/// away for a few days. On this phone only, a list to each account.
///
/// Like [SessionStore], `instance` writes nothing until `main()` calls
/// [enable]: tests are left without preferences or timers. A failed read or
/// write costs the listener a repeat, never the feed.
class ExploreMemory {
  ExploreMemory({
    Future<SharedPreferences> Function()? prefs,
    DateTime Function()? now,
    this.writeAfter = const Duration(seconds: 3),
    bool enabled = true,
  })  : _prefs = prefs ?? SharedPreferences.getInstance,
        _now = now ?? DateTime.now,
        _enabled = enabled;

  static final ExploreMemory instance = ExploreMemory(enabled: false);

  static const storageKey = 'explore_shown_v1';
  static const capacity = 400;
  static const keepDays = 5;

  /// Where [identity]'s list is kept: `AuthService.identityKey`, which is made
  /// of ids and never of anything from a cookie.
  static String keyFor(String identity) => '$storageKey:$identity';

  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;

  /// How long after a song is shown the list is written.
  final Duration writeAfter;

  bool _enabled;
  void enable() => _enabled = true;

  final _lists = <String, _ShownList>{};
  Timer? _write;

  int get _today => _now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  _ShownList _list(String identity) => _lists[identity] ??= _ShownList();

  int lengthOf([String identity = 'anon']) => _list(identity).songs.length;

  Future<void> load([String identity = 'anon']) =>
      _list(identity).loading ??= _load(identity, _list(identity).songs);

  Future<void> _load(String identity, Map<String, (String, int)> songs) async {
    if (!_enabled) return;
    try {
      final raw = (await _prefs()).getString(keyFor(identity));
      if (raw == null) return;
      final today = _today;
      // What was shown while this was being read is newer: it goes last.
      final meanwhile = Map.of(songs);
      songs.clear();
      for (final entry in jsonDecode(raw) as List) {
        final [id as String, key as String, day as int] = entry as List;
        if (today - day < keepDays) songs[id] = (key, day);
      }
      for (final e in meanwhile.entries) {
        songs.remove(e.key);
        songs[e.key] = e.value;
      }
      _trim(songs);
    } catch (_) {}
  }

  /// Every id and song key shown in the last [keepDays] days, with how many
  /// days ago that was.
  Map<String, int> recentAges([String identity = 'anon']) {
    final today = _today;
    final ages = <String, int>{};
    for (final e in _list(identity).songs.entries) {
      final (key, day) = e.value;
      final age = today - day;
      if (age >= keepDays) continue;
      ages[e.key] = age;
      ages[key] = age;
    }
    return ages;
  }

  void record(String id, String songKey, [String identity = 'anon']) {
    final list = _list(identity);
    list.songs.remove(id);
    list.songs[id] = (songKey, _today);
    _trim(list.songs);
    if (!_enabled) return;
    list.unwritten = true;
    _write ??= Timer(writeAfter, flush);
  }

  static void _trim(Map<String, (String, int)> songs) {
    while (songs.length > capacity) {
      songs.remove(songs.keys.first);
    }
  }

  Future<void> flush() async {
    _write?.cancel();
    _write = null;
    if (!_enabled) return;
    for (final identity in _lists.keys.toList()) {
      final list = _lists[identity];
      if (list == null || !list.unwritten) continue;
      list.unwritten = false;
      try {
        // Never write over a list that has not been read yet.
        await load(identity);
        final p = await _prefs();
        // Forgotten while this waited.
        if (!identical(_lists[identity], list)) continue;
        await p.setString(
            keyFor(identity),
            jsonEncode([
              for (final e in list.songs.entries)
                [e.key, e.value.$1, e.value.$2]
            ]));
      } catch (_) {}
    }
  }

  /// Drops the lists of a removed account, of each of its channels.
  Future<void> forget(String accountId) async {
    bool theirs(String identity) =>
        identity == accountId || identity.startsWith('${accountId}_');
    _lists.removeWhere((identity, _) => theirs(identity));
    if (!_enabled) return;
    try {
      final p = await _prefs();
      for (final key in p.getKeys().toList()) {
        if (key.startsWith('$storageKey:') &&
            theirs(key.substring(storageKey.length + 1))) {
          await p.remove(key);
        }
      }
    } catch (_) {}
  }
}

class _ShownList {
  /// id -> (song key, day shown); oldest first.
  final songs = <String, (String, int)>{};
  Future<void>? loading;
  bool unwritten = false;
}
