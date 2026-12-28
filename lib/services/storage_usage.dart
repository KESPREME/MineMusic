// lib/services/storage_usage.dart
//
// HOW MUCH ROOM THE APP TAKES, split the way Settings shows it: downloaded
// songs, cached images, and everything else that is only a cache.
//
// Paths are resolved on the UI isolate (path_provider needs the platform
// channel); the directory walk runs on its own isolate, so a few thousand
// cached files never touch the frame.

import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

@immutable
class StorageUsage {
  const StorageUsage({this.downloads = 0, this.images = 0, this.other = 0});

  /// Downloaded songs and their covers.
  final int downloads;

  /// The network image cache.
  final int images;

  /// Streamed audio, canvas video, saved lyrics and other temporary files.
  final int other;

  int get total => downloads + images + other;

  @override
  bool operator ==(Object other) =>
      other is StorageUsage &&
      other.downloads == downloads &&
      other.images == images &&
      other.other == this.other;

  @override
  int get hashCode => Object.hash(downloads, images, other);
}

/// Where to look. [cacheRoots] are walked for "other"; [imageCache] is counted
/// on its own and skipped inside them.
@immutable
class StoragePaths {
  const StoragePaths({
    required this.downloads,
    required this.imageCache,
    this.cacheRoots = const [],
    this.cacheFiles = const [],
  });

  final String downloads;
  final String imageCache;
  final List<String> cacheRoots;

  /// Single files that are caches but live outside [cacheRoots].
  final List<String> cacheFiles;
}

/// The name flutter_cache_manager gives the image cache `cached_network_image`
/// uses.
const String kImageCacheFolder = 'libCachedImageData';

/// The app's real directories. Anything that cannot be asked for (a test, an
/// unsupported platform) is left out rather than failing the measurement.
Future<StoragePaths> appStoragePaths() async {
  Future<String?> path(Future<Object> Function() get) async {
    try {
      final v = await get();
      return v is Directory ? v.path : v as String;
    } catch (_) {
      return null;
    }
  }

  final support = await path(getApplicationSupportDirectory);
  final temp = await path(getTemporaryDirectory);
  final cache = await path(getApplicationCacheDirectory);
  final databases = await path(getDatabasesPath);
  return StoragePaths(
    downloads: support == null ? '' : '$support/offline_music',
    imageCache: temp == null ? '' : '$temp/$kImageCacheFolder',
    // On Android both are the same folder; a set counts it once.
    cacheRoots: <String>{if (temp != null) temp, if (cache != null) cache}.toList(),
    cacheFiles: [if (databases != null) '$databases/lyrics_cache.db'],
  );
}

/// Measures [paths] on a background isolate.
Future<StorageUsage> measureStorage(StoragePaths paths) =>
    Isolate.run(() => walkStorage(paths));

/// The walk itself, synchronous: run it off the UI isolate.
StorageUsage walkStorage(StoragePaths paths) {
  String norm(String p) => p.replaceAll('\\', '/');

  int size(String root, {String? skip}) {
    if (root.isEmpty) return 0;
    var total = 0;
    final pending = <Directory>[Directory(root)];
    while (pending.isNotEmpty) {
      final dir = pending.removeLast();
      final List<FileSystemEntity> entries;
      try {
        if (!dir.existsSync()) continue;
        entries = dir.listSync(followLinks: false);
      } on FileSystemException {
        continue; // Gone or unreadable: a cache may be trimmed under us.
      }
      for (final e in entries) {
        if (skip != null && norm(e.path) == skip) continue;
        if (e is Directory) {
          pending.add(e);
        } else if (e is File) {
          try {
            total += e.lengthSync();
          } on FileSystemException {
            continue;
          }
        }
      }
    }
    return total;
  }

  final images = norm(paths.imageCache);
  var other = 0;
  for (final root in paths.cacheRoots) {
    other += size(root, skip: images);
  }
  for (final file in paths.cacheFiles) {
    try {
      final f = File(file);
      if (f.existsSync()) other += f.lengthSync();
    } on FileSystemException {
      // Not there: nothing to count.
    }
  }
  return StorageUsage(
    downloads: size(paths.downloads),
    images: size(paths.imageCache),
    other: other,
  );
}

/// "0 MB", "740 KB", "86 MB", "1.3 GB".
String formatStorage(int bytes) {
  if (bytes <= 0) return '0 MB';
  const kb = 1000, mb = 1000 * kb, gb = 1000 * mb;
  if (bytes < mb) return '${(bytes / kb).ceil()} KB';
  if (bytes < 10 * mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes < gb) return '${(bytes / mb).round()} MB';
  return '${(bytes / gb).toStringAsFixed(1)} GB';
}
