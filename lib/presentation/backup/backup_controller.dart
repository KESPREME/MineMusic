// Where Backup and restore is, for whichever theme is drawing it.

import 'package:flutter/foundation.dart';

import '../../services/backup/backup_service.dart';
import 'backup_copy.dart';
import 'backup_files.dart';

enum BackupStage { idle, saving, opening, preview, restoring }

class BackupController extends ChangeNotifier {
  BackupController({
    required this.service,
    required this.files,
    required this.hooks,
  });

  final BackupService service;
  final BackupFiles files;
  final RestoreHooks hooks;

  BackupStage _stage = BackupStage.idle;
  BackupStage get stage => _stage;

  /// A file is being read or written: nothing else can be started.
  bool get busy =>
      _stage != BackupStage.idle && _stage != BackupStage.preview;

  /// The checked file, while the listener chooses what to do with it.
  BackupData? get found => _found;
  BackupData? _found;

  /// What just happened, in plain words.
  String? get message => _message;
  String? _message;
  bool get failed => _failed;
  bool _failed = false;

  /// When the state Undo puts back was kept; null when there is nothing.
  DateTime? get undoSince => _undoSince;
  DateTime? _undoSince;

  bool get withSettings => _withSettings;
  bool _withSettings = false;

  bool _disposed = false;

  void _set(BackupStage stage, {String? message, bool failed = false}) {
    _stage = stage;
    _message = message;
    _failed = failed;
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    _undoSince = await service.undoSince();
    if (!_disposed) notifyListeners();
  }

  void setWithSettings(bool value) {
    _withSettings = value;
    notifyListeners();
  }

  Future<void> save() async {
    if (_stage != BackupStage.idle) return;
    _set(BackupStage.saving);
    try {
      final file = await service.export();
      final saved = await files.save(file.name, file.built.bytes);
      _set(BackupStage.idle,
          message: saved ? savedMessage(file.built.data) : null);
    } catch (e) {
      debugPrint('Backup: save failed: $e');
      _set(BackupStage.idle,
          message: 'The backup could not be saved. Try another place.',
          failed: true);
    }
  }

  Future<void> open() async {
    if (_stage != BackupStage.idle) return;
    _set(BackupStage.opening);
    try {
      final bytes = await files.pick();
      if (bytes == null) return _set(BackupStage.idle);
      _found = await service.read(bytes);
      _withSettings = false;
      _set(BackupStage.preview);
    } on BackupProblem catch (e) {
      _set(BackupStage.idle, message: e.message, failed: true);
    } catch (e) {
      debugPrint('Backup: open failed: $e');
      _set(BackupStage.idle,
          message: 'The file could not be read. Nothing was changed.',
          failed: true);
    }
  }

  void cancel() {
    if (_stage != BackupStage.preview) return;
    _found = null;
    _set(BackupStage.idle);
  }

  Future<void> restore(RestoreMode mode) async {
    final backup = _found;
    if (_stage != BackupStage.preview || backup == null) return;
    await _apply(
      () => service.restore(backup, mode,
          hooks: hooks, settings: _withSettings),
      mode == RestoreMode.add
          ? 'The backup was added to what was here.'
          : 'What was here was replaced with the backup.',
    );
  }

  Future<void> undo() async {
    if (_stage != BackupStage.idle || _undoSince == null) return;
    await _apply(() => service.undo(hooks: hooks),
        'What was here before the restore is back.');
  }

  Future<void> _apply(Future<void> Function() change, String done) async {
    _found = null;
    _set(BackupStage.restoring);
    String message = done;
    var failed = false;
    try {
      await change();
    } on BackupProblem catch (e) {
      message = e.message;
      failed = true;
    } catch (e) {
      debugPrint('Backup: restore failed: $e');
      message = 'Something went wrong. Open Mine Music again and check your '
          'library.';
      failed = true;
    }
    _undoSince = await service.undoSince();
    _set(BackupStage.idle, message: message, failed: failed);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
