// Backup and restore, from the stored values to the file and back.
//
// A restore goes: hold the app's own writers, keep a copy of the present state,
// write the changes down, make them, let the app read them again. Sign-in data
// is in secure storage, which nothing here opens.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_platform.dart';
import 'backup_file.dart';
import 'backup_keys.dart';
import 'backup_merge.dart';
import 'restore_journal.dart';
import 'restore_signal.dart';

export 'backup_file.dart'
    show BackupData, BackupProblem, BackupSummary, BuiltBackup, kMaxBackupBytes;
export 'backup_merge.dart' show RestoreMode;

/// The running app's side of a restore.
abstract class RestoreHooks {
  /// Stop writing what is in memory: the stored values are about to change.
  Future<void> hold();

  /// Read the stored values again, and write again.
  Future<void> reload();
}

class BackupService {
  BackupService({
    Future<Directory> Function()? folder,
    Future<Directory> Function()? coversFolder,
    Future<SharedPreferences> Function()? prefs,
    Future<AppInfo> Function()? appInfo,
    DateTime Function()? now,
  })  : _folder = folder ?? _appFolder,
        _covers = coversFolder ?? _appCovers,
        _prefs = prefs ?? SharedPreferences.getInstance,
        _appInfo = appInfo ?? AppPlatform.info,
        _now = now ?? DateTime.now;

  final Future<Directory> Function() _folder;
  final Future<Directory> Function() _covers;
  final Future<SharedPreferences> Function() _prefs;
  final Future<AppInfo> Function() _appInfo;
  final DateTime Function() _now;

  static Future<Directory> _appFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}${Platform.pathSeparator}backup');
  }

  /// Where picked covers are (widgets/playlist/playlist_cover_store.dart).
  static Future<Directory> _appCovers() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}${Platform.pathSeparator}playlist_covers');
  }

  Future<RestoreJournal> _journal() async => RestoreJournal(await _folder());

  /// The allow list's values as stored now.
  static Map<String, Object> _stored(SharedPreferences prefs) {
    final values = <String, Object>{};
    for (final key in prefs.getKeys()) {
      if (backupKeyFor(key) == null) continue;
      final value = prefs.get(key);
      if (value is List) {
        values[key] = List<String>.from(value);
      } else if (value != null) {
        values[key] = value;
      }
    }
    return values;
  }

  /// The file to save: its name, bytes and what is in it.
  Future<({String name, BuiltBackup built})> export() async {
    final now = _now();
    final info = await _appInfo();
    final built = await compute(
      buildBackup,
      BackupRequest(
        stored: _stored(await _prefs()),
        createdAt: now,
        appVersion: info.isKnown ? info.versionName : '',
        coversPath: (await _covers()).path,
      ),
    );
    return (name: backupFileName(now), built: built);
  }

  /// Checks a picked file. Throws [BackupProblem]; changes nothing.
  Future<BackupData> read(Uint8List bytes) async {
    if (bytes.length > kMaxBackupBytes) throw BackupProblem.tooLarge;
    return compute(readBackup, bytes);
  }

  /// Restores [backup]. With [RestoreMode.add], [settings] takes the file's
  /// settings as well.
  Future<void> restore(
    BackupData backup,
    RestoreMode mode, {
    required RestoreHooks hooks,
    bool settings = false,
  }) =>
      _change(hooks, (prefs, present, journal) async {
        final covers = await _covers();
        final plan = await compute(
          planRestore,
          RestoreRequest(
            present: present,
            backup: backup,
            mode: mode,
            settings: settings,
            coversPath: covers.path,
          ),
        );
        final copy = await compute(encodePlan, (
          plan: <String, Object?>{...present},
          note: <String, Object?>{'createdAt': _now().toIso8601String()},
        ));
        await writeWhole(journal.pendingSafety, copy);
        return plan;
      });

  /// When the state Undo would put back was kept; null when there is none.
  Future<DateTime?> undoSince() async {
    try {
      final file = (await _journal()).safety;
      if (!await file.exists()) return null;
      final copy = await compute(decodePlan, await file.readAsString());
      return DateTime.tryParse('${copy.note['createdAt']}');
    } catch (e) {
      debugPrint('BackupService: the safety copy could not be read: $e');
      return null;
    }
  }

  /// Puts back what was here before the last restore.
  Future<void> undo({required RestoreHooks hooks}) =>
      _change(hooks, dropSafety: true, (prefs, present, journal) async {
        final RestorePlan before;
        try {
          before = (await compute(
                  decodePlan, await journal.safety.readAsString()))
              .plan;
        } catch (_) {
          throw const BackupProblem(
              'The copy from before the restore could not be read. Nothing was '
              'changed.');
        }
        return {
          for (final key in {...present.keys, ...before.keys}) key: before[key],
        };
      });

  Future<void> _change(
    RestoreHooks hooks,
    Future<RestorePlan> Function(SharedPreferences prefs,
            Map<String, Object> present, RestoreJournal journal)
        plan, {
    bool dropSafety = false,
  }) async {
    final prefs = await _prefs();
    final journal = await _journal();
    try {
      await hooks.hold();
      final present = _stored(prefs);
      final RestorePlan changes;
      try {
        changes = await plan(prefs, present, journal);
        await journal.write(changes, dropSafety: dropSafety);
      } on BackupProblem {
        rethrow;
      } catch (e) {
        debugPrint('BackupService: restore not started: $e');
        throw const BackupProblem(
            'The restore could not start, so nothing was changed. Check that '
            'the phone has free space.');
      }
      try {
        await RestoreJournal.apply(prefs, changes);
        await journal.finish(dropSafety: dropSafety);
        restoreUnfinished = false;
      } catch (e) {
        debugPrint('BackupService: restore failed, going back: $e');
        await _goBack(prefs, journal, {
          for (final key in changes.keys) key: present[key],
        });
      }
    } finally {
      await hooks.reload();
    }
  }

  Future<Never> _goBack(SharedPreferences prefs, RestoreJournal journal,
      RestorePlan before) async {
    try {
      // The journal now leads back, so a start after a crash does too.
      await journal.write(before);
      if (await journal.pendingSafety.exists()) {
        await journal.pendingSafety.delete();
      }
      await RestoreJournal.apply(prefs, before);
      await journal.finish();
      restoreUnfinished = false;
    } catch (e) {
      debugPrint('BackupService: going back is left for the next start: $e');
      restoreUnfinished = true;
      throw const BackupProblem(
          'The restore failed part way. Close Mine Music and open it again to '
          'put things back.');
    }
    throw const BackupProblem(
        'The restore failed, so nothing was changed. Check that the phone has '
        'free space.');
  }

  /// Finishes a restore the last run did not. Before anything reads
  /// preferences. Sets [restoreUnfinished] when it cannot.
  Future<void> recover() async {
    restoreUnfinished = false;
    for (var tries = 0; tries < 2; tries++) {
      try {
        final journal = await _journal();
        if (!await journal.folder.exists()) return;
        await journal.recover(await _prefs());
        restoreUnfinished = false;
        return;
      } catch (e) {
        debugPrint('BackupService: recovery failed: $e');
        // With no journal there is nothing a later start would write.
        try {
          restoreUnfinished = await (await _journal()).journal.exists();
        } catch (_) {}
      }
    }
  }
}
