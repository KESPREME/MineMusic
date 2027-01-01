// The backup file: one JSON document, versioned, typed and checksummed.
//
//   {"format": "mine-music-backup", "version": 1, "checksum": sha256(data),
//    "data": {"createdAt", "app", "entries": {key: {"t", "v"}},
//             "covers": {name: base64}, "unreadable": [key]}}
//
// Everything here is pure or plain file reading, so that it can run on another
// isolate (a large library is megabytes of JSON).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'backup_keys.dart';

const String kBackupFormat = 'mine-music-backup';
const int kBackupVersion = 1;
const int kMaxBackupBytes = 64 * 1024 * 1024;
const int kMaxCoverBytes = 3 * 1024 * 1024;
const int kMaxCoversBytes = 30 * 1024 * 1024;

/// A cover that is in the file.
const String kCoverInFile = 'backup-cover:';

/// A cover too big for the file: its name in the app's own cover folder, which
/// still has it when the file comes back to the same phone.
const String kCoverOnPhone = 'backup-cover-kept:';

/// Something to tell the listener, in plain words.
class BackupProblem implements Exception {
  const BackupProblem(this.message);

  static const damaged =
      BackupProblem('This file is damaged, so nothing was changed.');
  static const notABackup =
      BackupProblem('This is not a Mine Music backup. Nothing was changed.');
  static const tooLarge = BackupProblem(
      'This file is too large to be a Mine Music backup. Nothing was changed.');
  static const tooMuch = BackupProblem(
      'There is too much here for one backup file, so none was made.');
  static const newer = BackupProblem(
      'This backup was made by a newer version of Mine Music. Update the app, '
      'then restore it. Nothing was changed.');

  final String message;

  @override
  String toString() => message;
}

/// What a file holds, for the listener to look at before choosing.
class BackupSummary {
  const BackupSummary({
    this.playlists = 0,
    this.liked = 0,
    this.history = 0,
    this.plays = 0,
    this.settings = 0,
  });

  final int playlists;
  final int liked;
  final int history;
  final int plays;
  final int settings;
}

class BackupData {
  const BackupData({
    required this.values,
    required this.createdAt,
    required this.appVersion,
    this.covers = const {},
    this.unreadable = const [],
    this.skippedCovers = 0,
    this.summary = const BackupSummary(),
  });

  /// Preferences values: String, bool, int, double or a list of strings.
  final Map<String, Object> values;

  final DateTime createdAt;
  final String appVersion;

  /// Name to base64, referred to by a playlist's `imageUrl`.
  final Map<String, String> covers;

  /// Keys the phone could not read when the file was made. Restoring leaves
  /// them alone.
  final List<String> unreadable;

  /// Covers too big to be in the file (known only when it is made).
  final int skippedCovers;

  final BackupSummary summary;
}

String backupFileName(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '$kBackupFormat-${now.year}-${two(now.month)}-${two(now.day)}.json';
}

// ── Typed values ──────────────────────────────────────────────────────────

/// [value] with its type, or null when it is not a preferences value.
Map<String, Object?>? encodeValue(Object? value) => switch (value) {
      String v => {'t': 's', 'v': v},
      bool v => {'t': 'b', 'v': v},
      int v => {'t': 'i', 'v': v},
      double v when v.isFinite => {'t': 'd', 'v': v},
      List v when v.every((e) => e is String) => {'t': 'l', 'v': v},
      _ => null,
    };

/// The value behind [encodeValue]. Throws [BackupProblem.damaged].
Object decodeValue(Object? entry) {
  if (entry is Map) {
    final v = entry['v'];
    switch (entry['t']) {
      case 's' when v is String:
        return v;
      case 'b' when v is bool:
        return v;
      case 'i' when v is int:
        return v;
      case 'd' when v is num:
        return v.toDouble();
      case 'l' when v is List && v.every((e) => e is String):
        return List<String>.from(v);
    }
  }
  throw BackupProblem.damaged;
}

bool _hasType(Object value, BackupType type) => switch (type) {
      BackupType.text => value is String,
      BackupType.flag => value is bool,
      BackupType.whole => value is int,
      BackupType.decimal => value is double,
      BackupType.textList => value is List<String>,
    };

Object? _tryJson(String s) {
  try {
    return jsonDecode(s);
  } catch (_) {
    return null;
  }
}

/// Whether [value] is what [key] stores.
bool fitsKey(Object value, BackupKey key) {
  if (!_hasType(value, key.type)) return false;
  return switch (key.shape) {
    BackupShape.plain => true,
    BackupShape.jsonList => _tryJson(value as String) is List,
    BackupShape.jsonMap => _tryJson(value as String) is Map,
  };
}

// ── Making a file ─────────────────────────────────────────────────────────

/// What [buildBackup] needs, in one sendable piece.
class BackupRequest {
  const BackupRequest({
    required this.stored,
    required this.createdAt,
    required this.appVersion,
    required this.coversPath,
  });

  /// The stored values, of which only the allow list's are used.
  final Map<String, Object> stored;
  final DateTime createdAt;
  final String appVersion;

  /// The app's own folder of playlist covers. No other file is ever read.
  final String coversPath;
}

class BuiltBackup {
  const BuiltBackup(this.bytes, this.data);

  final Uint8List bytes;
  final BackupData data;
}

/// Makes the file: picks what may be in it, takes in the picked covers and
/// writes it out. Reads cover files, so run it off the UI isolate.
///
/// Never one that [readBackup] would refuse for its size: the covers go first,
/// and if that is not enough it throws [BackupProblem.tooMuch].
BuiltBackup buildBackup(BackupRequest request, {int most = kMaxBackupBytes}) {
  final whole = _build(request, _CoverPacker(request.coversPath));
  if (whole.bytes.length <= most) return whole;
  final bare = _build(request, _CoverPacker(request.coversPath, room: 0));
  if (bare.bytes.length <= most) return bare;
  throw BackupProblem.tooMuch;
}

BuiltBackup _build(BackupRequest request, _CoverPacker covers) {
  final values = <String, Object>{};
  final unreadable = <String>[];
  for (final key in request.stored.keys.toList()..sort()) {
    final spec = backupKeyFor(key);
    if (spec == null) continue;
    final value = request.stored[key]!;
    if (!fitsKey(value, spec)) {
      unreadable.add(key);
      continue;
    }
    values[key] = switch (spec.merge) {
      BackupMerge.songs ||
      BackupMerge.history =>
        _rewrite(value as String, _cleanSongs),
      BackupMerge.playlists =>
        _rewrite(value as String, (list) => _cleanPlaylists(list, covers)),
      _ => value,
    };
  }
  final data = BackupData(
    values: values,
    createdAt: request.createdAt,
    appVersion: request.appVersion,
    covers: covers.packed,
    unreadable: unreadable,
    skippedCovers: covers.skipped,
    summary: summarise(values),
  );
  return BuiltBackup(writeBackup(data), data);
}

Uint8List writeBackup(BackupData data, {int version = kBackupVersion}) {
  final body = <String, Object?>{
    'createdAt': data.createdAt.toIso8601String(),
    'app': data.appVersion,
    'entries': {
      for (final e in data.values.entries)
        if (encodeValue(e.value) != null) e.key: encodeValue(e.value),
    },
    'covers': data.covers,
    'unreadable': data.unreadable,
  };
  final encoded = jsonEncode(body);
  final sum = sha256.convert(utf8.encode(encoded));
  return utf8.encode('{"format":"$kBackupFormat","version":$version,'
      '"checksum":"$sum","data":$encoded}');
}

/// [change] applied to the list in [stored]; the text itself when nothing did.
String _rewrite(String stored, bool Function(List<Object?> list) change) {
  final list = jsonDecode(stored) as List<Object?>;
  return change(list) ? jsonEncode(list) : stored;
}

/// Drops audio links: they are for one address and expire, and they are not
/// part of a library.
bool _cleanSongs(List<Object?> songs) {
  var changed = false;
  for (final song in songs) {
    if (song is! Map) continue;
    final url = song['previewUrl'];
    if (url is! String || !url.startsWith('http')) continue;
    if (Uri.tryParse(url)?.host.endsWith('googlevideo.com') ?? false) {
      song['previewUrl'] = '';
      changed = true;
    }
  }
  return changed;
}

bool _cleanPlaylists(List<Object?> playlists, _CoverPacker covers) {
  var changed = false;
  for (final playlist in playlists) {
    if (playlist is! Map) continue;
    final tracks = playlist['tracks'];
    if (tracks is List<Object?> && _cleanSongs(tracks)) changed = true;
    final image = playlist['imageUrl'];
    if (image is String && isFileImage(image)) {
      playlist['imageUrl'] = covers.pack(image);
      changed = true;
    }
  }
  return changed;
}

/// Whether a playlist's picture is a file on this phone rather than a link.
bool isFileImage(String image) =>
    image.startsWith('file:') ||
    (image.isNotEmpty &&
        !image.contains('://') &&
        !image.startsWith(kCoverInFile) &&
        !image.startsWith(kCoverOnPhone));

final RegExp coverName =
    RegExp(r'^[0-9a-f]{16}\.(jpg|jpeg|png|webp|gif|bmp|heic)$');
final RegExp coverBaseName =
    RegExp(r'^[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp|gif|bmp|heic)$');

class _CoverPacker {
  _CoverPacker(String folder, {this.room = kMaxCoversBytes})
      : _folder = Directory(folder);

  final Directory _folder;

  /// For all covers together.
  final int room;
  final Map<String, String> packed = {};
  int skipped = 0;
  int _bytes = 0;

  /// What stands for the picture at [path] in the file.
  String pack(String path) {
    try {
      final named = path.startsWith('file:')
          ? File.fromUri(Uri.parse(path))
          : File(path);
      final base = named.uri.pathSegments.last;
      // By name, and only out of the app's own folder, whatever the path says.
      if (!coverBaseName.hasMatch(base)) return '';
      final file = File('${_folder.path}${Platform.pathSeparator}$base');
      if (!file.existsSync()) return '';
      final length = file.lengthSync();
      if (length > kMaxCoverBytes || _bytes + length > room) {
        skipped++;
        return '$kCoverOnPhone$base';
      }
      final bytes = file.readAsBytesSync();
      final dot = base.lastIndexOf('.');
      var name = '${sha256.convert(bytes).toString().substring(0, 16)}'
          '${dot < 0 ? '.jpg' : base.substring(dot).toLowerCase()}';
      if (!coverName.hasMatch(name)) {
        name = '${name.substring(0, 16)}.jpg';
      }
      if (!packed.containsKey(name)) {
        packed[name] = base64Encode(bytes);
        _bytes += length;
      }
      return '$kCoverInFile$name';
    } catch (_) {
      skipped++;
      return '';
    }
  }
}

// ── Reading a file ────────────────────────────────────────────────────────

/// Checks the whole file and gives back what may be restored from it. Keys the
/// allow list does not know are left out, so a file can never write one.
/// Throws [BackupProblem]; nothing is touched by this.
BackupData readBackup(Uint8List bytes) {
  if (bytes.length > kMaxBackupBytes) throw BackupProblem.tooLarge;
  final Object? file;
  try {
    file = jsonDecode(utf8.decode(bytes));
  } catch (_) {
    // A backup starts the same way, so a cut one is told from a stray file.
    final head = utf8.decode(bytes.take(64).toList(), allowMalformed: true);
    throw head.contains(kBackupFormat)
        ? BackupProblem.damaged
        : BackupProblem.notABackup;
  }
  if (file is! Map || file['format'] != kBackupFormat) {
    throw BackupProblem.notABackup;
  }
  final version = file['version'];
  if (version is! int || version < 1) throw BackupProblem.damaged;
  if (version > kBackupVersion) throw BackupProblem.newer;
  final body = file['data'];
  if (body is! Map ||
      file['checksum'] !=
          sha256.convert(utf8.encode(jsonEncode(body))).toString()) {
    throw BackupProblem.damaged;
  }
  final entries = body['entries'];
  final createdAt = DateTime.tryParse('${body['createdAt']}');
  final app = body['app'];
  final covers = body['covers'];
  final unreadable = body['unreadable'];
  if (entries is! Map ||
      createdAt == null ||
      app is! String ||
      covers is! Map ||
      unreadable is! List) {
    throw BackupProblem.damaged;
  }

  final values = <String, Object>{};
  for (final e in entries.entries) {
    final spec = backupKeyFor('${e.key}');
    if (spec == null) continue;
    final value = decodeValue(e.value);
    if (!fitsKey(value, spec)) throw BackupProblem.damaged;
    values['${e.key}'] = value;
  }
  final pictures = <String, String>{};
  for (final e in covers.entries) {
    final name = '${e.key}';
    final data = e.value;
    if (!coverName.hasMatch(name) || data is! String) {
      throw BackupProblem.damaged;
    }
    try {
      base64Decode(data);
    } catch (_) {
      throw BackupProblem.damaged;
    }
    pictures[name] = data;
  }
  return BackupData(
    values: values,
    createdAt: createdAt,
    appVersion: app,
    covers: pictures,
    unreadable: [for (final k in unreadable) '$k'],
    summary: summarise(values),
  );
}

BackupSummary summarise(Map<String, Object> values) {
  int length(String key) {
    final s = values[key];
    final list = s is String ? _tryJson(s) : null;
    return list is List ? list.length : 0;
  }

  final log = values['listening_log_v1'];
  final decoded = log is String ? _tryJson(log) : null;
  final plays = decoded is Map ? decoded['plays'] : null;
  return BackupSummary(
    playlists: length('userPlaylists'),
    liked: length('likedSongs'),
    history: length('recentlyPlayed'),
    plays: plays is List ? plays.length : 0,
    settings: values.keys
        .where((k) => backupKeyFor(k)?.category == BackupCategory.settings)
        .length,
  );
}
