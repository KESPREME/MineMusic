import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The songs Explore has shown lately, kept between launches so that they stay
/// away for a few days. On this phone only.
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

  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;

  /// How long after a song is shown the list is written.
  final Duration writeAfter;

  bool _enabled;
  void enable() => _enabled = true;

  /// id -> (song key, day shown); oldest first.
  final _shown = <String, (String, int)>{};
  Future<void>? _loading;
  Timer? _write;

  int get _today => _now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  int get length => _shown.length;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (!_enabled) return;
    try {
      final raw = (await _prefs()).getString(storageKey);
      if (raw == null) return;
      final today = _today;
      // What was shown while this was being read is newer: it goes last.
      final meanwhile = Map.of(_shown);
      _shown.clear();
      for (final entry in jsonDecode(raw) as List) {
        final [id as String, key as String, day as int] = entry as List;
        if (today - day < keepDays) _shown[id] = (key, day);
      }
      for (final e in meanwhile.entries) {
        _shown.remove(e.key);
        _shown[e.key] = e.value;
      }
      _trim();
    } catch (_) {}
  }

  /// Every id and song key shown in the last [keepDays] days, with how many
  /// days ago that was.
  Map<String, int> recentAges() {
    final today = _today;
    final ages = <String, int>{};
    for (final e in _shown.entries) {
      final (key, day) = e.value;
      final age = today - day;
      if (age >= keepDays) continue;
      ages[e.key] = age;
      ages[key] = age;
    }
    return ages;
  }

  void record(String id, String songKey) {
    _shown.remove(id);
    _shown[id] = (songKey, _today);
    _trim();
    if (!_enabled) return;
    _write ??= Timer(writeAfter, flush);
  }

  void _trim() {
    while (_shown.length > capacity) {
      _shown.remove(_shown.keys.first);
    }
  }

  Future<void> flush() async {
    _write?.cancel();
    _write = null;
    if (!_enabled) return;
    try {
      // Never write over a list that has not been read yet.
      await load();
      final p = await _prefs();
      await p.setString(
          storageKey,
          jsonEncode([
            for (final e in _shown.entries) [e.key, e.value.$1, e.value.$2]
          ]));
    } catch (_) {}
  }
}
