import 'dart:convert';
import 'dart:io';

import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> song(String id, {String previewUrl = '', String? art}) => {
      'id': id,
      'trackName': 'Song $id',
      'artistName': 'Artist',
      'albumName': 'Album',
      'albumId': null,
      'previewUrl': previewUrl,
      'albumArtUrl': art ?? '',
      'source': 'youtube',
      'duration': 180000,
      'genre': null,
      'isExplicit': false,
    };

Map<String, Object?> playlist(String id, List<String> songs,
        {String? name,
        String image = '',
        bool pinned = false,
        int? order,
        int? updated}) =>
    {
      'id': id,
      'name': name ?? 'List $id',
      'imageUrl': image,
      'tracks': [for (final s in songs) song(s)],
      if (pinned) 'pinned': true,
      if (order != null) 'order': order,
      if (updated != null) 'updatedAt': updated,
    };

String songs(List<String> ids) => jsonEncode([for (final id in ids) song(id)]);

List<String> ids(Object? stored) => [
      for (final e in jsonDecode(stored! as String) as List)
        (e as Map)['id'] as String,
    ];

/// A play log; [plays] are (start second, milliseconds, song).
String log(List<(int, int, String)> plays, {Map<String, int>? untracked}) =>
    jsonEncode({
      'v': 1,
      'tracks': {
        for (final p in plays) p.$3: {'t': 'Song ${p.$3}'},
      },
      'untracked': untracked ?? {},
      'plays': [
        for (final p in plays) [p.$1, p.$2, p.$3],
      ],
    });

class FakeHooks implements RestoreHooks {
  final List<String> calls = [];

  @override
  Future<void> hold() async => calls.add('hold');

  @override
  Future<void> reload() async => calls.add('reload');
}

/// A phone: its own folders, and the mock preferences.
class Phone {
  Phone(this.root, {Future<SharedPreferences> Function()? prefs}) {
    service = BackupService(
      folder: () async => folder,
      coversFolder: () async => covers,
      prefs: prefs,
      appInfo: () async =>
          const AppInfo(versionName: '1.2.1', versionCode: 106),
      now: () => DateTime(2027, 1, 1, 12),
    );
  }

  final Directory root;
  late final BackupService service;
  Directory get folder =>
      Directory('${root.path}${Platform.pathSeparator}backup');
  Directory get covers =>
      Directory('${root.path}${Platform.pathSeparator}playlist_covers');
  File file(String name) =>
      File('${folder.path}${Platform.pathSeparator}$name');
}

/// Everything stored, for "nothing changed".
Future<Map<String, Object?>> everything() async {
  final p = await SharedPreferences.getInstance();
  return {for (final k in p.getKeys().toList()..sort()) k: p.get(k)};
}
