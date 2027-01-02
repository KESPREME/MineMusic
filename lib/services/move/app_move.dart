import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/track.dart';
import '../app_platform.dart';
import '../auth_service.dart';
import '../backup/backup_keys.dart';
import '../backup/backup_service.dart';
import '../backup/restore_signal.dart';
import '../innertube/innertube_service.dart';
import '../update/update_downloader.dart';
import '../update/update_repository.dart';
import '../welcome/welcome_store.dart';

typedef MoveProgress = void Function(String step, double? fraction);

class LowSpace implements Exception {
  const LowSpace(this.bytes);
  final int bytes;
}

class _BeforeStartup implements RestoreHooks {
  @override
  Future<void> hold() async {}
  @override
  Future<void> reload() async {}
}

/// The source owns consent and expiry. The destination keeps completed files
/// across interruptions and records its receipt before asking for deletion.
class AppMove {
  AppMove({
    BackupService? backup,
    this.channel = const MethodChannel('mine_music/move'),
    this.free = AppPlatform.freeBytes,
    this.support = getApplicationSupportDirectory,
    this.validate = _validate,
    Future<Directory> Function()? updatesDir,
    UpdateRepository Function()? repository,
    UpdateDownloader Function()? downloader,
    Future<bool> Function()? canInstall,
    Future<void> Function()? openInstallSettings,
    Future<InstallResult> Function(String path)? installApk,
  })  : backup = backup ?? BackupService(),
        _updatesDir = updatesDir ?? _defaultUpdatesDir,
        _repository = repository ?? (() => UpdateRepository()),
        _downloader = downloader ?? (() => UpdateDownloader()),
        _canInstall = canInstall ?? AppPlatform.canInstall,
        _openInstallSettings =
            openInstallSettings ?? AppPlatform.openInstallSettings,
        _installApk = installApk ?? AppPlatform.installApk;

  final BackupService backup;
  final MethodChannel channel;
  final Future<int?> Function(String) free;
  final Future<Directory> Function() support;
  final Future<void> Function(Map<String, String>) validate;
  final Future<Directory> Function() _updatesDir;
  final UpdateRepository Function() _repository;
  final UpdateDownloader Function() _downloader;
  final Future<bool> Function() _canInstall;
  final Future<void> Function() _openInstallSettings;
  final Future<InstallResult> Function(String path) _installApk;

  /// Playlist pictures too large to come along. The playlists do.
  int coversLeft = 0;
  static const _downloads = 'downloadedTracks';
  static const _reserve = 16 * 1024 * 1024;

  static Future<Directory> _defaultUpdatesDir() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates/move');

  Future<bool> canInstall() => _canInstall();
  Future<void> openInstallSettings() => _openInstallSettings();
  Future<InstallResult> installApk(String path) => _installApk(path);

  Future<int?> freeBytes() async => free((await support()).path);

  static Future<void> _validate(Map<String, String> headers) async {
    await InnerTubeService.instance
        .fetchAccountIdentity(authHeaders: headers, diagnostics: false);
  }

  Future<bool> get trusted async =>
      await channel.invokeMethod<bool>('trusted') == true;
  Future<bool> get moved async =>
      await channel.invokeMethod<bool>('moved') == true;
  Future<bool> consumePeerOpened() async {
    try {
      return await channel.invokeMethod<bool>('peerOpened') == true;
    } catch (_) {
      return false;
    }
  }
  Future<void> action(String method) => channel.invokeMethod<void>(method);
  Future<Directory> get _folder async =>
      Directory((await channel.invokeMethod<String>('folder'))!);

  Future<void> _space(int bytes) async {
    final needed = bytes + _reserve;
    if ((await free((await support()).path) ?? 0) < needed) {
      throw LowSpace(needed);
    }
  }

  Future<Successor> successor() async {
    final repo = _repository();
    try {
      return await repo.successor((await AppPlatform.info()).abis);
    } finally {
      repo.close();
    }
  }

  Future<void> clearDownloads() async {
    try {
      final dir = await _updatesDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  Future<File> download(Successor next, MoveProgress report) async {
    final asset = next.release.asset!;
    final downloader = _downloader();
    try {
      // Stored in cache/updates/move/ so UpdateService._sweep() never wipes
      // a verified APK or resumable .part file across restarts or kills, while
      // remaining inside UpdateFileProvider's allowed cache/updates/ tree.
      final dir = await _updatesDir();
      await dir.create(recursive: true);
      final target = File('${dir.path}/${asset.name}');
      final alreadyVerified = await downloader.isVerified(target, asset);
      if (!alreadyVerified) {
        // Drop stale move APKs from older releases, keep only current target/part.
        try {
          await for (final entry in dir.list(followLinks: false)) {
            if (entry is! File) continue;
            final base = entry.uri.pathSegments.last;
            if (base != asset.name && base != '${asset.name}.part') {
              try {
                await entry.delete();
              } catch (_) {}
            }
          }
        } catch (_) {}
        final part = File('${target.path}.part');
        final have = await part.exists() ? await part.length() : 0;
        final remaining = asset.size > have ? asset.size - have : 0;
        await _space(remaining + asset.size);
      }
      final result = alreadyVerified
          ? DownloadOutcome.completed(target)
          : await downloader.download(asset,
              dir: dir,
              onProgress: (p) => report(
                  p.total > 0
                      ? 'Downloading Mine Music · ${(p.fraction * 100).round()}%'
                      : 'Downloading Mine Music',
                  p.fraction),
              onVerifying: () => report('Checking the installer', null));
      if (alreadyVerified) {
        report('Checking the installer', null);
      }
      if (result is! DownloadCompleted ||
          await channel.invokeMethod<bool>('verify', {
                'path': result.file.path,
                'build': next.release.build,
                'certificate': next.certificate
              }) !=
              true) {
        if (result is DownloadCompleted) {
          try {
            await result.file.delete();
          } catch (_) {}
        }
        throw const FormatException();
      }
      return result.file;
    } finally {
      downloader.close();
    }
  }

  Future<Directory> get _music async =>
      Directory('${(await support()).path}/offline_music')
          .create(recursive: true);

  List<Map<String, dynamic>> _tracks(SharedPreferences prefs) {
    final raw = prefs.getString(_downloads) ?? '[]';
    return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
  }

  static String _id(Map<String, dynamic> row) {
    final id = row['id'] as String;
    if (id.isEmpty ||
        id.contains('/') ||
        id.contains(r'\') ||
        id != Track.fromJson(row['track']).id) {
      throw const FormatException();
    }
    return id;
  }

  static const _fields = {'filePath': 'mp3', 'artPath': 'jpg'};

  Future<int> estimate() async {
    final prefs = await SharedPreferences.getInstance();
    final dir = await _music;
    int bytes = _reserve;
    for (final row in _tracks(prefs)) {
      for (final ext in _fields.values) {
        final file = File('${dir.path}/${_id(row)}.$ext');
        if (await file.exists()) bytes += await file.length();
      }
    }
    return bytes;
  }

  Future<Map<String, dynamic>> _describe(File f, String name) async => {
        'name': name,
        'size': await f.length(),
        'sha256': (await sha256.bind(f.openRead()).first).toString(),
      };

  Future<void> prepare(MoveProgress report) async {
    report('Preparing your library', null);
    final session = (await channel.invokeMethod<String>('begin'))!;
    try {
      final dir = await _folder;
      final prefs = await SharedPreferences.getInstance();
      final music = await _music;
      final before = prefs.getString(_downloads);
      // A song whose file is already gone cannot be copied, and must not hold
      // everything else back.
      final tracks = <Map<String, dynamic>>[];
      for (final row in _tracks(prefs)) {
        if (await File('${music.path}/${_id(row)}.mp3').exists() ||
            await File('${row['filePath']}').exists()) {
          tracks.add(row);
        }
      }
      final built = (await backup.export()).built;
      if (built.data.unreadable.isNotEmpty) {
        throw const FormatException();
      }
      await _space(built.bytes.length * 2);
      final library = await File('${dir.path}/library')
          .writeAsBytes(built.bytes, flush: true);
      int number = 0;
      for (final (i, row) in tracks.indexed) {
        final id = _id(row);
        report('Checking song ${i + 1} of ${tracks.length}', i / tracks.length);
        for (final field in _fields.entries) {
          final file = File('${music.path}/$id.${field.value}');
          if (field.key == 'artPath' && !await file.exists()) {
            row[field.key] = null;
            continue;
          }
          final name = '${number++}';
          await channel
              .invokeMethod<void>('register', {'file': file.path, 'name': name});
          row[field.key] = await _describe(file, name);
        }
      }
      if (before != prefs.getString(_downloads)) throw const FormatException();
      await File('${dir.path}/index').writeAsString(
          jsonEncode({
            'session': session,
            'coversLeft': built.data.skippedCovers,
            'library': await _describe(library, 'library'),
            'tracks': tracks,
          }),
          flush: true);
      await channel
          .invokeMethod<void>('seal', {'signedIn': AuthService().isLoggedIn});
    } catch (_) {
      await action('cancel');
      rethrow;
    }
  }

  Future<File> _copy(Directory dir, String name, int limit) async {
    await channel.invokeMethod<void>('copy', {'name': name, 'limit': limit});
    return File('${dir.path}/incoming');
  }

  Future<bool> _valid(File file, Map spec) async =>
      await file.exists() &&
      await file.length() == spec['size'] &&
      (await sha256.bind(file.openRead()).first).toString() == spec['sha256'];

  Future<void> _receive(Directory dir, Map spec, File target) async {
    if (await _valid(target, spec)) return;
    await _space(spec['size']);
    final part = await _copy(dir, spec['name'], spec['size']);
    if (!await _valid(part, spec)) throw const FormatException();
    await part.rename(target.path);
  }

  /// Whether a launch should ask. After "Not now" only a move started in the
  /// original asks again.
  Future<bool> get shouldOffer async {
    try {
      final later = File('${(await _folder).path}/later');
      return !await later.exists() || await status() == 'ready';
    } catch (_) {
      return true;
    }
  }

  Future<void> later() async {
    await File('${(await _folder).path}/later').create();
  }

  Future<String?> status() => channel.invokeMethod<String>('status');

  Future<void> receive(
    MoveProgress report, {
    RestoreHooks? hooks,
    bool mergeOnly = false,
  }) async {
    final dir = await _folder;
    final pending = File('${dir.path}/pending');
    final state = await status();
    if (state != 'ready') {
      if (state != null &&
          await pending.exists() &&
          await pending.readAsString() == state) {
        await pending.rename('${dir.path}/done');
        return;
      }
      throw const FormatException();
    }
    await backup.recover();
    if (restoreUnfinished) throw const FormatException();
    final part = await _copy(dir, 'index', 64 * 1024 * 1024);
    final index = jsonDecode(await part.readAsString());
    await part.delete();
    final session = index['session'] as String;
    final params = {'session': session};
    coversLeft = (index['coversLeft'] as num?)?.toInt() ?? 0;
    final tracks = (index['tracks'] as List).cast<Map<String, dynamic>>();
    final library = File('${dir.path}/library');
    await _receive(dir, index['library'], library);
    final data = await backup.read(await library.readAsBytes());
    final prefs = await SharedPreferences.getInstance();
    final music = await _music;
    final before = prefs.getString(_downloads);
    final local = _tracks(prefs);
    final existing = {for (final row in local) _id(row): row};
    final jobs = <(Map, File)>[];
    for (final row in tracks) {
      final id = _id(row);
      final here = existing[id];
      if (here != null && await File(here['filePath']).exists()) continue;
      if (here != null) local.remove(here);
      for (final field in _fields.entries) {
        final spec = row[field.key];
        if (spec == null && field.key == 'artPath') continue;
        final file = File('${music.path}/$id.${field.value}');
        if (!await _valid(file, spec)) jobs.add((spec, file));
        row[field.key] = file.path;
      }
      local.add(row);
    }
    await _space(jobs.fold<int>(
        await library.length() * 2, (n, j) => n + (j.$1['size'] as int)));
    for (final (i, (spec, file)) in jobs.indexed) {
      report('Copying downloads · ${i + 1} of ${jobs.length}', i / jobs.length);
      await _receive(dir, spec, file);
    }
    report('Restoring your library', null);
    final encoded = jsonEncode(local);
    if (prefs.getString(_downloads) != before ||
        !await prefs.setString(_downloads, encoded)) {
      throw const FormatException();
    }
    await prefs.reload();
    if (prefs.getString(_downloads) != encoded) throw const FormatException();
    final merge = mergeOnly || prefs.getKeys().any((k) => backupKeyFor(k) != null);
    await backup.restore(data, merge ? RestoreMode.add : RestoreMode.replace,
        hooks: hooks ?? _BeforeStartup(), settings: !merge);
    report('Checking your sign-in', null);
    final payload =
        (await channel.invokeMapMethod<Object?, Object?>('accounts', params))!;
    await AuthService().acceptMove(payload, validate);
    if (!await prefs.setString(WelcomeStore.key,
        const WelcomeState(WelcomeStatus.completed).encode())) {
      throw const FormatException();
    }
    await pending.writeAsString(session, flush: true);
    await library.delete();
    if (await channel.invokeMethod<String>('confirm', params) != session) {
      throw const FormatException();
    }
    await pending.rename('${dir.path}/done');
  }
}
