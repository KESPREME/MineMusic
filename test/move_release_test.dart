import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/services/update/update_repository.dart';

void main() {
  test('both update feeds keep their package after the bridge is frozen',
      () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final apk = File('${dir.path}/a')..writeAsStringSync('fixture');
    for (final build in [150, 151]) {
      final version = build == 150 ? '1.5.0' : '1.5.1';
      final out = '${dir.path}/$build';
      final process = await Process.run('dart', [
        'tool/release/prepare.dart',
        'notes',
        '--repo',
        'O/R',
        '--name',
        version,
        '--build',
        '$build',
        '--tag',
        'v$version+$build',
        '--apk',
        apk.path,
        '--apk-arm64',
        apk.path,
        '--out',
        out,
        '--from',
        'HEAD',
        '--to',
        'HEAD',
        '--images',
        '${dir.path}/none',
        if (build == 150) ...[
          '--bridge-arm64',
          apk.path,
          '--bridge-armv7',
          apk.path,
          '--bridge-x86_64',
          apk.path,
        ] else ...[
          '--bridge-manifest',
          '${dir.path}/150/update.json',
          '--bridge-arm64',
          '${dir.path}/150/MineMusic-old-app-update-1.5.0-arm64-v8a.apk',
          '--bridge-armv7',
          '${dir.path}/150/MineMusic-old-app-update-1.5.0-armeabi-v7a.apk',
          '--bridge-x86_64',
          '${dir.path}/150/MineMusic-old-app-update-1.5.0-x86_64.apk',
        ],
      ]);
      expect(process.exitCode, 0, reason: process.stderr.toString());
      final files = Directory(out).listSync();
      expect(
          files.any((f) => f.uri.pathSegments.last.endsWith('.bin')), isFalse);
      final rest = {
        'tag_name': 'v$version+$build',
        'assets': [
          for (final file in files)
            {
              'name': file.uri.pathSegments.last,
              'browser_download_url': 'https://x/${file.uri.pathSegments.last}'
            }
        ]
      };
      final mock = MockClient((r) async => http.Response.bytes(
          r.url.host == 'x'
              ? File('$out${r.url.path}').readAsBytesSync()
              : utf8.encode(jsonEncode(rest)),
          200));
      const abis = ['arm64-v8a'];
      for (final id in [AppPlatform.bridge, AppPlatform.standard]) {
        final repo = UpdateRepository(client: mock, packageName: id);
        final result = await repo.fetchLatest(
            channel: UpdateChannel.stable, abis: abis) as Fetched;
        expect(result.release!.build, id == AppPlatform.bridge ? 150 : build);
        expect(result.release!.asset!.url, endsWith('.apk'));
        expect(
            result.release!.asset!.name,
            id == AppPlatform.bridge
                ? 'MineMusic-old-app-update-1.5.0-arm64-v8a.apk'
                : 'MineMusic-$version.apk');
        if (id == AppPlatform.bridge) {
          expect((await repo.successor(abis)).release.build, build);
        }
      }
      final m = jsonDecode(File('$out/update-app.json').readAsStringSync())
          as Map<String, dynamic>;
      for (final entry
          in {'package': 'other', 'certificate': 'bad', 'build': 149}.entries) {
        expect(() => Successor.parse({...m, entry.key: entry.value}, abis),
            throwsFormatException);
      }
      for (final field in ['size', 'sha256']) {
        final bad = jsonDecode(jsonEncode(m));
        bad['assets'][0][field] = field == 'size' ? 0 : 'bad';
        expect(() => Successor.parse(bad, abis), throwsFormatException);
      }
      File('$out/update-app.json').deleteSync();
      final fallback = await UpdateRepository(
              client: mock, packageName: AppPlatform.standard)
          .fetchLatest(channel: UpdateChannel.stable, abis: abis);
      expect((fallback as Fetched).release, isNull);
    }
  });
}
