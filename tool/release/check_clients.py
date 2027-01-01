"""Exercise the real released UpdateRepository.fetchLatest implementations
from v1.1.0+103, v1.2.0+105, v1.2.1+106, v1.3.0+107, v1.3.1+108, and v1.4.0+110
with mock HTTP against the prepared release directory AND a simulated 1.6.0
later release.

Matrix per legacy client:
  - ABIs: arm64, armv7-only, x86_64
  - update.json: present, missing, 404, broken
  - channels: stable, beta
  - asset orders: new-app first, bridge first, interleaved
  - releases: current (1.5.0) and later (1.6.0 with frozen bridge APKs attached)

Also verifies the new app's strict update-app.json feed.
"""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

directory = Path(sys.argv[1]).resolve()
manifest = json.loads((directory / 'update.json').read_text(encoding='utf-8'))
app_manifest = json.loads(
    (directory / 'update-app.json').read_text(encoding='utf-8'))
assert manifest['successor'] == app_manifest

clients = [
    'v1.1.0+103',
    'v1.2.0+105',
    'v1.2.1+106',
    'v1.3.0+107',
    'v1.3.1+108',
    'v1.4.0+110',
]

Path('build').mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir='build') as scratch:
    root = Path(scratch).resolve()
    imports = []
    client_runners = []
    for i, tag in enumerate(clients):
        archive = subprocess.check_output(
            ['git', 'archive', '--format=zip', tag, 'lib/services/update'])
        with zipfile.ZipFile(io.BytesIO(archive)) as files:
            files.extractall(root / str(i))
        imports.append(
            f"import '{i}/lib/services/update/update_repository.dart' as v{i};")
        imports.append(
            f"import '{i}/lib/services/update/update_models.dart' as m{i};")
        client_runners.append(f"""
  group('legacy client {tag}', () {{
    test('never picks the new-ID APK across all ABIs, manifest states, channels, orders, and 1.6.0', () async {{
      var cases = 0;
      for (final rel in scenarios) {{
        for (final channel in [m{i}.UpdateChannel.stable, m{i}.UpdateChannel.beta]) {{
          for (final manifestState in ['present', 'missing', '404', 'broken']) {{
            for (final order in ['new_first', 'bridge_first', 'interleaved']) {{
              for (final phone in phones) {{
                final client = mockClientFor(
                  scenario: rel,
                  manifestState: manifestState,
                  order: order,
                  isPrerelease: channel == m{i}.UpdateChannel.beta,
                );
                final repo = v{i}.UpdateRepository(
                  client: client,
                  repo: 'KESPREME/MineMusic',
                );
                final res = await repo.fetchLatest(
                  channel: channel,
                  abis: phone.abis,
                );
                expect(res, isA<v{i}.Fetched>(),
                    reason: '{tag} ${{rel.label}} $channel $manifestState $order ${{phone.label}}');
                final info = (res as v{i}.Fetched).release;
                expect(info, isNotNull,
                    reason: '{tag} ${{rel.label}} $channel $manifestState $order ${{phone.label}}');
                final asset = info!.asset;
                expect(asset, isNotNull,
                    reason: '{tag} ${{rel.label}} $channel $manifestState $order ${{phone.label}}');
                expect(asset!.name, 'MineMusic-old-app-update-1.5.0-${{phone.expectedAbi}}.apk',
                    reason: '{tag} ${{rel.label}} $channel $manifestState $order ${{phone.label}} got ${{asset.name}}');
                expect(asset.name, isNot(equals('MineMusic-1.5.0.apk')));
                expect(asset.name, isNot(equals('MineMusic-1.5.0-all-phones.apk')));
                expect(asset.name, isNot(equals('MineMusic-1.6.0.apk')));
                expect(asset.name, isNot(equals('MineMusic-1.6.0-all-phones.apk')));
                expect(asset.sha256, bridgeShaByAbi[phone.expectedAbi],
                    reason: '{tag} checksum mismatch for ${{phone.expectedAbi}} ($manifestState)');
                if (manifestState == 'present') {{
                  expect(info.version, '1.5.0');
                  expect(info.build, 150);
                  expect(asset.url, contains('/v1.5.0%2B150/MineMusic-old-app-update-1.5.0-${{phone.expectedAbi}}.apk'));
                }}
                cases++;
              }}
            }}
          }}
        }}
      }}
      expect(cases, 144);
    }});
  }});
""")

    test_file = root / 'compatibility_test.dart'
    test_source = f"""
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/update/update_models.dart' as cur_m;
import 'package:music_streaming_app/services/update/update_repository.dart' as cur;
{chr(10).join(imports)}

class _Phone {{
  const _Phone(this.label, this.abis, this.expectedAbi, this.expectedNewAppAbi);
  final String label;
  final List<String> abis;
  final String expectedAbi;
  final String expectedNewAppAbi;
}}

class _Scenario {{
  const _Scenario({{
    required this.label,
    required this.tag,
    required this.version,
    required this.build,
    required this.updateJson,
    required this.updateAppJson,
    required this.restAssets,
    required this.shaByFile,
  }});
  final String label;
  final String tag;
  final String version;
  final int build;
  final String updateJson;
  final String updateAppJson;
  final List<Map<String, dynamic>> restAssets;
  final Map<String, String> shaByFile;
}}

const _phones = [
  _Phone('arm64', ['arm64-v8a', 'armeabi-v7a'], 'arm64-v8a', 'arm64-v8a'),
  _Phone('armv7-only', ['armeabi-v7a'], 'armeabi-v7a', 'universal'),
  _Phone('x86_64', ['x86_64', 'x86'], 'x86_64', 'universal'),
];

void main() {{
  final dir = Directory(r'{directory.as_posix()}');
  final updateRaw = File('${{dir.path}}/update.json').readAsStringSync();
  final updateAppRaw = File('${{dir.path}}/update-app.json').readAsStringSync();
  final updateMap = jsonDecode(updateRaw) as Map<String, dynamic>;
  final updateAppMap = jsonDecode(updateAppRaw) as Map<String, dynamic>;

  final bridgeShaByAbi = <String, String>{{}};
  for (final raw in (updateMap['assets'] as List)) {{
    final a = raw as Map<String, dynamic>;
    bridgeShaByAbi[a['abi'] as String] = a['sha256'] as String;
  }}

  Map<String, dynamic> restEntry(String name, String tag, int size) => {{
        'name': name,
        'state': 'uploaded',
        'size': size,
        'browser_download_url':
            'https://github.com/KESPREME/MineMusic/releases/download/${{Uri.encodeComponent(tag)}}/${{Uri.encodeComponent(name)}}',
      }};

  final currentTag = updateAppMap['tag'] as String;
  final currentRest = <Map<String, dynamic>>[];
  final currentShas = <String, String>{{}};
  for (final entity in dir.listSync().whereType<File>()) {{
    final name = entity.uri.pathSegments.last;
    if (name == 'notes.md') continue;
    currentRest.add(restEntry(name, currentTag, entity.lengthSync()));
    if (name.endsWith('.sha256')) {{
      currentShas[name] = entity.readAsStringSync();
    }}
  }}

  // Build a realistic later 1.6.0+151 release that attaches the frozen bridge
  // APKs and .sha256 siblings alongside MineMusic-1.6.0.apk and
  // MineMusic-1.6.0-all-phones.apk.
  const nextTag = 'v1.6.0+151';
  const nextArmSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const nextUniSha = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  final nextAppMap = Map<String, dynamic>.from(updateAppMap)
    ..['version'] = '1.6.0'
    ..['build'] = 151
    ..['tag'] = nextTag
    ..['title'] = 'Mine Music 1.6.0'
    ..['assets'] = [
      {{
        'name': 'MineMusic-1.6.0.apk',
        'abi': 'arm64-v8a',
        'url': 'https://github.com/KESPREME/MineMusic/releases/download/v1.6.0%2B151/MineMusic-1.6.0.apk',
        'size': 45000000,
        'sha256': nextArmSha,
      }},
      {{
        'name': 'MineMusic-1.6.0-all-phones.apk',
        'abi': 'universal',
        'url': 'https://github.com/KESPREME/MineMusic/releases/download/v1.6.0%2B151/MineMusic-1.6.0-all-phones.apk',
        'size': 120000000,
        'sha256': nextUniSha,
      }},
    ];
  final nextUpdateMap = Map<String, dynamic>.from(updateMap)
    ..['successor'] = nextAppMap;
  final nextShas = <String, String>{{
    'MineMusic-1.6.0.apk.sha256': '$nextArmSha  MineMusic-1.6.0.apk\\n',
    'MineMusic-1.6.0-all-phones.apk.sha256': '$nextUniSha  MineMusic-1.6.0-all-phones.apk\\n',
    for (final e in currentShas.entries)
      if (e.key.startsWith('MineMusic-old-app-update-1.5.0-')) e.key: e.value,
  }};
  final nextRest = <Map<String, dynamic>>[
    restEntry('MineMusic-1.6.0.apk', nextTag, 45000000),
    restEntry('MineMusic-1.6.0.apk.sha256', nextTag, 90),
    restEntry('MineMusic-1.6.0-all-phones.apk', nextTag, 120000000),
    restEntry('MineMusic-1.6.0-all-phones.apk.sha256', nextTag, 100),
    for (final a in currentRest)
      if ((a['name'] as String).startsWith('MineMusic-old-app-update-1.5.0-'))
        restEntry(a['name'] as String, nextTag, a['size'] as int),
    restEntry('update.json', nextTag, 2000),
    restEntry('update-app.json', nextTag, 2000),
  ];

  final scenarios = [
    _Scenario(
      label: 'current',
      tag: currentTag,
      version: updateAppMap['version'] as String,
      build: updateAppMap['build'] as int,
      updateJson: updateRaw,
      updateAppJson: updateAppRaw,
      restAssets: currentRest,
      shaByFile: currentShas,
    ),
    _Scenario(
      label: 'later-1.6.0',
      tag: nextTag,
      version: '1.6.0',
      build: 151,
      updateJson: jsonEncode(nextUpdateMap),
      updateAppJson: jsonEncode(nextAppMap),
      restAssets: nextRest,
      shaByFile: nextShas,
    ),
  ];

  List<Map<String, dynamic>> orderedAssets(
    List<Map<String, dynamic>> all,
    String order,
    bool includeManifest,
    bool includeAppManifest,
  ) {{
    final filtered = [
      for (final a in all)
        if ((includeManifest || a['name'] != 'update.json') &&
            (includeAppManifest || a['name'] != 'update-app.json'))
          a,
    ];
    final newApks = filtered
        .where((a) =>
            (a['name'] as String).endsWith('.apk') &&
            !(a['name'] as String).startsWith('MineMusic-old-app-update-'))
        .toList();
    final bridges = filtered
        .where((a) =>
            (a['name'] as String).endsWith('.apk') &&
            (a['name'] as String).startsWith('MineMusic-old-app-update-'))
        .toList();
    final rest = filtered
        .where((a) => !(a['name'] as String).endsWith('.apk'))
        .toList();
    switch (order) {{
      case 'new_first':
        return [...newApks, ...bridges, ...rest];
      case 'bridge_first':
        return [...bridges.reversed, ...newApks.reversed, ...rest];
      case 'interleaved':
        final out = <Map<String, dynamic>>[];
        final maxLen = newApks.length > bridges.length ? newApks.length : bridges.length;
        for (var k = 0; k < maxLen; k++) {{
          if (k < newApks.length) out.add(newApks[k]);
          if (k < bridges.length) out.add(bridges[bridges.length - 1 - k]);
        }}
        return [...out, ...rest];
      default:
        throw ArgumentError(order);
    }}
  }}

  MockClient mockClientFor({{
    required _Scenario scenario,
    required String manifestState,
    required String order,
    String appManifestState = 'present',
    bool isPrerelease = false,
  }}) {{
    final assets = orderedAssets(
      scenario.restAssets,
      order,
      manifestState != 'missing',
      appManifestState != 'missing',
    );
    final releaseObj = <String, dynamic>{{
      'tag_name': scenario.tag,
      'name': 'Mine Music ${{scenario.version}}',
      'draft': false,
      'prerelease': isPrerelease,
      'published_at': '2027-01-02T00:00:00Z',
      'html_url': 'https://github.com/KESPREME/MineMusic/releases/tag/${{Uri.encodeComponent(scenario.tag)}}',
      'body': '## New\\n- Move to the new app ID',
      'assets': assets,
    }};
    return MockClient((req) async {{
      final path = req.url.path;
      if (path.endsWith('/releases/latest')) {{
        return http.Response(jsonEncode(releaseObj), 200,
            headers: {{'content-type': 'application/json', 'etag': '"e1"'}});
      }}
      if (path.endsWith('/releases')) {{
        return http.Response(jsonEncode([releaseObj]), 200,
            headers: {{'content-type': 'application/json', 'etag': '"e2"'}});
      }}
      if (path.endsWith('/update.json')) {{
        if (manifestState == '404') return http.Response('not found', 404);
        if (manifestState == 'broken') return http.Response('{{not valid json', 200);
        return http.Response(scenario.updateJson, 200,
            headers: {{'content-type': 'application/json'}});
      }}
      if (path.endsWith('/update-app.json')) {{
        if (appManifestState == '404') return http.Response('not found', 404);
        if (appManifestState == 'broken') return http.Response('{{broken', 200);
        return http.Response(scenario.updateAppJson, 200,
            headers: {{'content-type': 'application/json'}});
      }}
      final fileName = Uri.decodeComponent(path.split('/').last);
      final shaText = scenario.shaByFile[fileName];
      if (shaText != null) {{
        return http.Response(shaText, 200,
            headers: {{'content-type': 'text/plain'}});
      }}
      return http.Response('unexpected: ${{req.url}}', 404);
    }});
  }}

  final phones = _phones;
{chr(10).join(client_runners)}

  group('new app strict feed (io.github.kespreme.minemusic)', () {{
    test('picks MineMusic-<ver>.apk for arm64 and MineMusic-<ver>-all-phones.apk for others, rejects broken/404 feed', () async {{
      for (final rel in scenarios) {{
        for (final phone in phones) {{
          final client = mockClientFor(
            scenario: rel,
            manifestState: 'present',
            order: 'bridge_first',
          );
          final repo = cur.UpdateRepository(
            client: client,
            repo: 'KESPREME/MineMusic',
            packageName: AppPlatform.standard,
          );
          final res = await repo.fetchLatest(
            channel: cur_m.UpdateChannel.stable,
            abis: phone.abis,
          );
          expect(res, isA<cur.Fetched>());
          final info = (res as cur.Fetched).release!;
          expect(info.version, rel.version);
          expect(info.build, rel.build);
          final expectedName = phone.expectedNewAppAbi == 'arm64-v8a'
              ? 'MineMusic-${{rel.version}}.apk'
              : 'MineMusic-${{rel.version}}-all-phones.apk';
          expect(info.asset!.name, expectedName);
          expect(info.asset!.abi, phone.expectedNewAppAbi);
        }}

        // Missing/broken update-app.json must NEVER fall back to REST assets.
        for (final bad in ['missing', '404', 'broken']) {{
          final client = mockClientFor(
            scenario: rel,
            manifestState: 'present',
            order: 'new_first',
            appManifestState: bad,
          );
          final repo = cur.UpdateRepository(
            client: client,
            repo: 'KESPREME/MineMusic',
            packageName: AppPlatform.standard,
          );
          final res = await repo.fetchLatest(
            channel: cur_m.UpdateChannel.stable,
            abis: ['arm64-v8a'],
          );
          expect(res, isA<cur.Fetched>());
          expect((res as cur.Fetched).release, isNull,
              reason: 'strict feed must refuse $bad update-app.json');
        }}
      }}
    }});

    test('bridge successor() picks the exact new-ID APK from update.json', () async {{
      for (final rel in scenarios) {{
        for (final phone in phones) {{
          final client = mockClientFor(
            scenario: rel,
            manifestState: 'present',
            order: 'new_first',
          );
          final repo = cur.UpdateRepository(
            client: client,
            repo: 'KESPREME/MineMusic',
            packageName: AppPlatform.bridge,
          );
          final next = await repo.successor(phone.abis);
          expect(next.release.version, rel.version);
          expect(next.release.build, rel.build);
          final expectedName = phone.expectedNewAppAbi == 'arm64-v8a'
              ? 'MineMusic-${{rel.version}}.apk'
              : 'MineMusic-${{rel.version}}-all-phones.apk';
          expect(next.release.asset!.name, expectedName);
        }}
      }}
    }});
  }});
}}
"""
    test_file.write_text(test_source, encoding='utf-8')
    subprocess.run(
        [shutil.which('flutter'), 'test', '--no-pub', str(test_file)],
        check=True,
    )
