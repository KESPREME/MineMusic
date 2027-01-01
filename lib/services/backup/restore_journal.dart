// Preferences have no way to change many keys at once. So a restore writes down
// all of its changes first (one file, put in place by a rename) and only then
// makes them. A crash before the rename leaves the old state; after it, the
// next start makes the rest of the changes.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_file.dart';
import 'backup_keys.dart';

/// A set of changes: key to new value, null to remove.
typedef RestorePlan = Map<String, Object?>;

String encodePlan(({RestorePlan plan, Map<String, Object?> note}) journal) =>
    jsonEncode({
      ...journal.note,
      'entries': {
        for (final e in journal.plan.entries) e.key: encodeValue(e.value),
      },
    });

/// Throws when [text] is not a whole journal. Keys outside the allow list are
/// dropped: nothing else is ever written from a file.
({RestorePlan plan, Map<String, Object?> note}) decodePlan(String text) {
  final map = jsonDecode(text) as Map<String, dynamic>;
  final entries = map['entries'] as Map<String, dynamic>;
  return (
    plan: {
      for (final e in entries.entries)
        if (backupKeyFor(e.key) != null)
          e.key: e.value == null ? null : decodeValue(e.value),
    },
    note: {...map}..remove('entries'),
  );
}

/// Writes [text] so that [file] holds the whole of it or what it held before.
Future<void> writeWhole(File file, String text) async {
  await file.parent.create(recursive: true);
  final part = File('${file.path}.part');
  await part.writeAsString(text, flush: true);
  await part.rename(file.path);
}

class RestoreJournal {
  RestoreJournal(this.folder);

  final Directory folder;

  File _file(String name) =>
      File('${folder.path}${Platform.pathSeparator}$name');

  File get journal => _file('restore_journal.json');

  /// The state before the last restore, for Undo.
  File get safety => _file('before_restore.json');

  /// The same while its restore is not through yet.
  File get pendingSafety => _file('before_restore.next.json');

  Future<void> write(RestorePlan plan, {bool dropSafety = false}) async {
    final text = await compute(encodePlan,
        (plan: plan, note: <String, Object?>{'dropSafety': dropSafety}));
    await writeWhole(journal, text);
  }

  /// Makes the changes. Doing it twice ends the same, so a replay is safe.
  static Future<void> apply(SharedPreferences prefs, RestorePlan plan) async {
    for (final e in plan.entries) {
      final done = await switch (e.value) {
        null => prefs.remove(e.key),
        String v => prefs.setString(e.key, v),
        bool v => prefs.setBool(e.key, v),
        int v => prefs.setInt(e.key, v),
        double v => prefs.setDouble(e.key, v),
        List<String> v => prefs.setStringList(e.key, v),
        _ => Future.value(false),
      };
      if (!done) throw const FileSystemException('A value was not saved');
    }
  }

  /// The changes are made: settles the safety copy and forgets the journal.
  Future<void> finish({bool dropSafety = false}) async {
    if (dropSafety) {
      if (await safety.exists()) await safety.delete();
    } else if (await pendingSafety.exists()) {
      await pendingSafety.rename(safety.path);
    }
    if (await journal.exists()) await journal.delete();
  }

  /// At start, before anything reads preferences: finishes a restore that was
  /// cut short.
  Future<void> recover(SharedPreferences prefs) async {
    if (!await journal.exists()) {
      // Cut short before anything changed.
      if (await pendingSafety.exists()) await pendingSafety.delete();
      return;
    }
    final ({RestorePlan plan, Map<String, Object?> note}) left;
    try {
      left = decodePlan(await journal.readAsString());
    } catch (e) {
      debugPrint('RestoreJournal: unreadable, dropped: $e');
      await journal.delete();
      return;
    }
    await apply(prefs, left.plan);
    await finish(dropSafety: left.note['dropSafety'] == true);
  }
}
