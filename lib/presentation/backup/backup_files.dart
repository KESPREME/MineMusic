// The system's own file picker, both ways.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../services/backup/backup_service.dart';

abstract class BackupFiles {
  /// False when the listener backed out.
  Future<bool> save(String name, Uint8List bytes);

  /// Null when the listener backed out.
  Future<Uint8List?> pick();
}

class SystemBackupFiles implements BackupFiles {
  const SystemBackupFiles();

  @override
  Future<bool> save(String name, Uint8List bytes) async =>
      await FilePicker.platform.saveFile(fileName: name, bytes: bytes) != null;

  @override
  Future<Uint8List?> pick() async {
    // Any type: not every file source calls a .json file JSON.
    final result = await FilePicker.platform.pickFiles(withData: false);
    final file = result?.files.single;
    final path = file?.path;
    if (file == null || path == null) return null;
    try {
      if (file.size > kMaxBackupBytes) throw BackupProblem.tooLarge;
      return await File(path).readAsBytes();
    } finally {
      // Android hands over a copy in the cache. Only that one goes: other
      // picked files there may be in use.
      if (Platform.isAndroid && path.contains('/cache/')) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
    }
  }
}
