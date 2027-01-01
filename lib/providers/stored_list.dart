// lib/providers/stored_list.dart
//
// A LIBRARY LIST AND WHAT IS STORED OF IT (playlists, liked songs, recently
// played). Reading one can be slow, or fail in part or altogether, and the
// listener keeps tapping meanwhile. The rules, once for all three:
//
//   - a bad entry costs that entry; it is written back as it was, and the
//     stored text is copied aside first;
//   - a read that fails leaves the list as it is, and nothing is written over
//     what could not be read;
//   - what was added or taken out while the first read ran holds.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/playlist.dart';
import '../models/track.dart';

List<dynamic> _decodeList(String s) => jsonDecode(s) as List<dynamic>;

/// One stored entry: what could be made of it, and whether that is all of it.
typedef StoredEntry<T> = (T?, bool);

class StoredList<T> {
  StoredList({
    required this.key,
    required this.parse,
    required this.toJson,
    required this.idOf,
    required this.items,
    required this.replace,
    required this.write,
    this.newFirst = false,
    this.limit,
  });

  final String key;
  final StoredEntry<T> Function(Object? entry) parse;
  final Object? Function(T item) toJson;
  final String Function(T item) idOf;

  /// The list on screen, and how to change it.
  final List<T> Function() items;
  final void Function(List<T> items) replace;

  /// Writes a list, newest write wins.
  final Future<void> Function(String key, List<Object?> Function() snapshot) write;

  /// Whether what is added goes before what was already there.
  final bool newFirst;
  final int? limit;

  Future<void>? _reading;
  bool _read = false;

  /// Moved on by every change (all of them save), so that a later read knows the
  /// screen has moved past what it read.
  int _edits = 0;

  /// Taken out before the first read finished.
  final Set<String> _removed = {};

  /// Stored entries this build cannot read.
  List<Object?> _unreadable = const [];

  String get copyKey => '${key}_unreadable';

  /// The stored list was replaced underneath (a restore): what is on screen
  /// gives way to it.
  Future<void> reload() {
    _read = false;
    _replacing = true;
    _removed.clear();
    _unreadable = const [];
    return load().whenComplete(() => _replacing = false);
  }

  bool _replacing = false;

  Future<void> load() {
    final reading = _run();
    _reading = reading;
    return reading.whenComplete(() {
      if (identical(_reading, reading)) _reading = null;
    });
  }

  Future<void> _run() async {
    final editsBefore = _edits;
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString(key);
      final read = <T>[];
      final unreadable = <Object?>[];
      if (s != null) {
        var whole = true;
        try {
          for (final entry in await compute(_decodeList, s)) {
            final (item, complete) = parse(entry);
            item == null ? unreadable.add(entry) : read.add(item);
            whole = whole && complete;
          }
        } catch (_) {
          whole = false;
        }
        // No copy, no "read": nothing may be saved over the only one.
        if (!whole && !await p.setString(copyKey, s)) return;
      }
      _unreadable = unreadable;
      if (!_read) {
        final kept = _replacing ? <T>[] : items();
        final here = {for (final item in kept) idOf(item), ..._removed};
        final stored = [
          for (final item in read)
            if (!here.contains(idOf(item))) item,
        ];
        final merged = newFirst ? [...kept, ...stored] : [...stored, ...kept];
        replace(limit == null ? merged : merged.take(limit!).toList());
        _read = true;
        _removed.clear();
      } else if (s != null && _edits == editsBefore) {
        replace(read);
      }
    } catch (e) {
      debugPrint('MusicProvider: $key could not be read: $e');
    }
  }

  /// [ids] were taken out. True when the list has not been read yet: the removal
  /// is remembered, and wants saving even if nothing on screen changed.
  bool forget(Iterable<String> ids) {
    if (_read) return false;
    _removed.addAll(ids);
    return true;
  }

  /// Writes the list on screen, after any read in progress. A list that was
  /// never read is read first, and left alone on disk if that fails.
  Future<void> save() {
    final saving = _save();
    _saving.add(saving);
    return saving.whenComplete(() => _saving.remove(saving));
  }

  final Set<Future<void>> _saving = {};

  /// Every save asked for so far is on disk, or has failed.
  Future<void> settled() async {
    while (_saving.isNotEmpty) {
      try {
        await Future.wait(_saving.toList());
      } catch (_) {}
      // Lets those that are done leave the set.
      await Future<void>.value();
    }
  }

  Future<void> _save() async {
    _edits++;
    final reading = _reading ?? (_read ? null : load());
    if (reading != null) await reading;
    if (!_read) return;
    await write(key, () => [for (final item in items()) toJson(item), ..._unreadable]);
  }
}

StoredEntry<Track> storedTrack(Object? entry) {
  try {
    return (Track.fromJson(Map<String, dynamic>.from(entry as Map)), true);
  } catch (_) {
    return (null, false);
  }
}

/// A bad song costs that song; a bad playlist, that playlist.
StoredEntry<Playlist> storedPlaylist(Object? entry) {
  try {
    return (Playlist.fromJson(Map<String, dynamic>.from(entry as Map)), true);
  } catch (_) {}
  try {
    final json = Map<String, dynamic>.from(entry as Map);
    json['tracks'] = [
      for (final t in json['tracks'] as List)
        if (storedTrack(t).$1 != null) t,
    ];
    return (Playlist.fromJson(json), false);
  } catch (_) {
    return (null, false);
  }
}
