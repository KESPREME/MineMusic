// tool/release/prepare.dart
//
// ONE COMMAND THAT TURNS "a build exists" INTO "a release is ready to publish".
//
//   dart run tool/release/prepare.dart plan   --ref refs/heads/master --run-number 42 [--prerelease]
//   dart run tool/release/prepare.dart notes  --repo O/R --name 1.5.0 --build 150 --tag 'v1.5.0+150' \
//        --apk build/standard-universal.apk --apk-arm64 build/standard-arm64.apk \
//        --bridge-arm64 build/bridge-arm64-v8a.apk --bridge-armv7 build/bridge-armeabi-v7a.apk \
//        --bridge-x86_64 build/bridge-x86_64.apk --out build/release
//
// `plan` prints GITHUB_OUTPUT lines (name, build, tag, fileId, prerelease, channel).
// `notes` writes into --out: the renamed APKs, their .sha256 files, update.json,
// update-app.json (for 1.5.0+), notes.md, and the images it will publish.
//
// Everything with logic in it lives in tool/release/src and is unit-tested; this
// file only reads arguments, the file system and git.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'src/commit_notes.dart';
import 'src/manifest.dart';
import 'src/version_plan.dart';

const String kBridgeTag = 'v1.5.0+150';
const String kBridgeVersion = '1.5.0';
const int kBridgeBuild = 150;
const String kOldPackage = 'com.example.music_streaming_app';
const String kNewPackage = 'io.github.kespreme.minemusic';

const List<(String abi, String optKey)> kBridgeAbis = [
  ('arm64-v8a', 'bridge-arm64'),
  ('armeabi-v7a', 'bridge-armv7'),
  ('x86_64', 'bridge-x86_64'),
];

String bridgeAssetName(String abi) =>
    'MineMusic-old-app-update-$kBridgeVersion-$abi.apk';

final RegExp _abiTokenInName = RegExp(
  r'arm64|armeabi-v7a|armv7|x86_64|x86-64|(?:^|[-_.])x86(?:[-_.]|$)',
  caseSensitive: false,
);

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: prepare.dart <plan|notes> [options]');
    exit(64);
  }
  final cmd = args.first;
  final opts = _parse(args.skip(1).toList());
  try {
    switch (cmd) {
      case 'plan':
        _plan(opts);
      case 'notes':
        await _notes(opts);
      default:
        stderr.writeln('unknown command: $cmd');
        exit(64);
    }
  } on FormatException catch (e) {
    stderr.writeln('error: ${e.message}');
    exit(1);
  }
}

Map<String, String> _parse(List<String> a) {
  final m = <String, String>{};
  for (var i = 0; i < a.length; i++) {
    if (!a[i].startsWith('--')) continue;
    final key = a[i].substring(2);
    if (i + 1 < a.length && !a[i + 1].startsWith('--')) {
      m[key] = a[++i];
    } else {
      m[key] = 'true';
    }
  }
  return m;
}

String _req(Map<String, String> o, String k) =>
    o[k] ?? (throw FormatException('missing --$k'));

void _plan(Map<String, String> o) {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final v = readPubspecVersion(pubspec) ??
      (throw const FormatException('pubspec.yaml has no version'));
  final plan = planVersion(
    pubspecVersion: v,
    ref: o['ref'] ?? 'refs/heads/master',
    runNumber: int.parse(o['run-number'] ?? '0'),
    offset: int.parse(o['offset'] ?? '100'),
    forcePrerelease: o['prerelease'] == 'true',
  );
  stdout
    ..writeln('name=${plan.name}')
    ..writeln('build=${plan.build}')
    ..writeln('tag=${plan.tag}')
    ..writeln('fileId=${plan.fileId}')
    ..writeln('prerelease=${plan.prerelease}')
    ..writeln('channel=${plan.channel}');
}

Future<void> _notes(Map<String, String> o) async {
  final repo = _req(o, 'repo');
  final name = _req(o, 'name');
  final build = int.parse(_req(o, 'build'));
  final tag = _req(o, 'tag');
  final apk = File(_req(o, 'apk'));
  final out = Directory(_req(o, 'out'))..createSync(recursive: true);
  final imagesDir = Directory(o['images'] ?? 'release/images');
  final fileId = '$name-b$build';
  final channel =
      (o['prerelease'] == 'true' || name.contains('-')) ? 'beta' : 'stable';

  if (!apk.existsSync()) throw FormatException('APK not found: ${apk.path}');

  final hasBridgeOpts = o.containsKey('bridge-arm64') ||
      o.containsKey('bridge-manifest');
  final isLegacyLine = RegExp(r'^1\.[0-4]\.').hasMatch(name);
  final splitMode = hasBridgeOpts || !isLegacyLine;
  if (splitMode && !hasBridgeOpts) {
    throw const FormatException('Missing bridge');
  }

  // 1. New-app APKs and checksums.
  // From 1.5.0 onward:
  //   arm64     -> MineMusic-<version>.apk           (no ABI token in name)
  //   universal -> MineMusic-<version>-all-phones.apk (no ABI token in name)
  // Explicit ABI stays in update-app.json; omitting ABI tokens from the new-app
  // filenames ensures legacy REST fallbacks always prefer the exact-ABI bridge
  // APKs regardless of asset order.
  final apkName = splitMode
      ? 'MineMusic-$name-all-phones.apk'
      : 'MineMusic-$fileId.apk';
  if (splitMode && _abiTokenInName.hasMatch(apkName)) {
    throw FormatException('New-app APK name must not contain ABI token: $apkName');
  }
  final target = File('${out.path}/$apkName');
  apk.copySync(target.path);
  final sha = (await sha256.bind(target.openRead()).first).toString();
  File('${out.path}/$apkName.sha256').writeAsStringSync('$sha  $apkName\n');

  final extra = <ApkAsset>[];
  final arm = o['apk-arm64'];
  if (arm != null && File(arm).existsSync()) {
    final armName = splitMode
        ? 'MineMusic-$name.apk'
        : 'MineMusic-$fileId-arm64-v8a.apk';
    if (splitMode && _abiTokenInName.hasMatch(armName)) {
      throw FormatException('New-app arm64 APK name must not contain ABI token: $armName');
    }
    final armFile = File('${out.path}/$armName');
    File(arm).copySync(armFile.path);
    final armSha = (await sha256.bind(armFile.openRead()).first).toString();
    File('${out.path}/$armName.sha256')
        .writeAsStringSync('$armSha  $armName\n');
    extra.add(ApkAsset(
      name: armName,
      abi: 'arm64-v8a',
      size: armFile.lengthSync(),
      sha256: armSha,
    ));
  }

  // 2. Images: banner + screenshots, each renamed with the build id.
  final banner = _findBanner(imagesDir, o['banner']);
  String? bannerName;
  if (banner != null) {
    bannerName = 'MineMusic-$fileId-banner.${_ext(banner.path)}';
    banner.copySync('${out.path}/$bannerName');
  }
  final captions = _readCaptions(imagesDir);
  final gallery = <(String, String)>[];
  for (final shot in _screenshots(imagesDir)) {
    final base = _base(shot.path);
    final assetName = 'MineMusic-$fileId-$base';
    shot.copySync('${out.path}/$assetName');
    gallery.add((assetName, captions[base] ?? captionFromFileName(base)));
  }

  // 3. Notes: a hand-written file wins; otherwise the commits since last release.
  final curatedFile = File('release/notes/$name.md');
  List<NoteSection> sections;
  String? title;
  String? summary;
  if (curatedFile.existsSync()) {
    final parsed = sectionsFromMarkdown(curatedFile.readAsStringSync());
    sections = parsed.sections;
    title = parsed.title;
    summary = parsed.summary;
    stderr.writeln('notes: using release/notes/$name.md');
  } else {
    final subjects = await _commitSubjects(o['from'], o['to'] ?? 'HEAD');
    sections = sectionsFromCommits(subjects);
    stderr.writeln('notes: ${subjects.length} commits -> '
        '${sections.fold<int>(0, (n, s) => n + s.items.length)} lines');
  }

  final prev = o['from'];
  final body = renderReleaseBody(
    appName: 'Mine Music',
    version: name,
    title: title,
    summary: summary,
    sections: sections,
    bannerUrl: bannerName == null ? null : assetUrl(repo, tag, bannerName),
    gallery: [
      for (final g in gallery) GalleryImage(assetUrl(repo, tag, g.$1), g.$2),
    ],
    compareUrl: prev == null || prev.isEmpty
        ? null
        : 'https://github.com/$repo/compare/${Uri.encodeComponent(prev)}...${Uri.encodeComponent(tag)}',
    sha256: extra.isNotEmpty && splitMode ? extra.first.sha256 : sha,
  );
  _refuseAsterisks('notes.md', body);
  File('${out.path}/notes.md').writeAsStringSync(body);

  // 4. update.json (and update-app.json from 1.5.0 onward).
  final manifest = buildManifest(ManifestInput(
    repo: repo,
    name: name,
    build: build,
    tag: tag,
    channel: channel,
    publishedAt: DateTime.now().toUtc(),
    apkName: apkName,
    apkSize: target.lengthSync(),
    apkSha256: sha,
    sections: sections,
    notesMarkdown: body,
    minSdk: int.tryParse(o['min-sdk'] ?? '') ?? 24,
    title: title ?? 'Mine Music $name',
    summary: summary,
    bannerName: bannerName,
    gallery: gallery,
    extraApks: extra,
  ));
  if (splitMode) {
    await _split(o, out, manifest, repo, tag);
  }
  final manifestText = encodeManifest(manifest);
  _refuseAsterisks('update.json', manifestText);
  File('${out.path}/update.json').writeAsStringSync(manifestText);

  stdout
    ..writeln('apk=${target.path}')
    ..writeln('sha256=$sha')
    ..writeln('arm64=${extra.isEmpty ? 'none' : extra.first.name}')
    ..writeln(
        'images=${[if (bannerName != null) bannerName, ...gallery.map((g) => g.$1)].length}');
}

/// The published notes are plain text with hyphen bullets. Text is cleaned on
/// the way in; this catches the rest (a caption, a heading of our own).
void _refuseAsterisks(String name, String text) {
  for (final line in const LineSplitter().convert(text)) {
    if (line.contains('*')) {
      throw FormatException(
          '$name must not contain an asterisk: ${line.trim()}');
    }
  }
}

File? _findBanner(Directory dir, String? override) {
  if (override != null && File(override).existsSync()) return File(override);
  if (!dir.existsSync()) return null;
  for (final f in dir.listSync().whereType<File>()) {
    final b = _base(f.path).toLowerCase();
    if (b.startsWith('banner.')) return f;
  }
  return null;
}

Iterable<File> _screenshots(Directory dir) {
  if (!dir.existsSync()) return const [];
  final files = dir
      .listSync()
      .whereType<File>()
      .where((f) =>
          RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(f.path))
      .where((f) => !_base(f.path).toLowerCase().startsWith('banner.'))
      .toList()
    ..sort((a, b) => _base(a.path).compareTo(_base(b.path)));
  return files.take(8);
}

Map<String, String> _readCaptions(Directory dir) {
  final f = File('${dir.path}/captions.json');
  if (!f.existsSync()) return const {};
  try {
    final j = jsonDecode(f.readAsStringSync());
    if (j is Map) {
      return {for (final e in j.entries) e.key.toString(): e.value.toString()};
    }
  } catch (_) {}
  return const {};
}

String _base(String path) => path.replaceAll('\\', '/').split('/').last;
String _ext(String path) => _base(path).split('.').last.toLowerCase();

Future<List<String>> _commitSubjects(String? from, String to) async {
  final range = (from == null || from.isEmpty) ? to : '$from..$to';
  final args = [
    'log',
    '--no-merges',
    '--pretty=format:%s',
    if (from == null || from.isEmpty) '-n40',
    range
  ];
  final r = await Process.run('git', args);
  if (r.exitCode != 0) {
    stderr.writeln('git log failed: ${r.stderr}');
    return const [];
  }
  return const LineSplitter().convert(r.stdout as String);
}

/// Prepares the dual feed (`update-app.json` for the permanent app ID,
/// `update.json` for the legacy ID) and attaches the three exact-ABI bridge
/// APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) + their `.sha256` siblings to
/// 1.5.0 and every later release.
Future<void> _split(
  Map<String, String> o,
  Directory out,
  Map<String, Object?> manifest,
  String repo,
  String tag,
) async {
  final certificate =
      File('release/signing-certificate.sha256').readAsStringSync().trim();
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(certificate)) {
    throw const FormatException('Invalid signing certificate digest');
  }
  final assets = manifest['assets'] as List;
  if (assets.length != 2) {
    throw const FormatException('Both arm64 and universal APKs are required');
  }
  for (final raw in assets) {
    final asset = raw as Map<String, Object?>;
    final name = asset['name'] as String;
    if (!name.endsWith('.apk') || _abiTokenInName.hasMatch(name)) {
      throw FormatException('Invalid successor APK name: $name');
    }
  }

  final app = <String, Object?>{
    ...manifest,
    'package': kNewPackage,
    'certificate': certificate,
  };
  final appText = encodeManifest(app);
  _refuseAsterisks('update-app.json', appText);
  File('${out.path}/update-app.json').writeAsStringSync(appText);

  if (tag == kBridgeTag &&
      manifest['version'] == kBridgeVersion &&
      manifest['build'] == kBridgeBuild) {
    final bridge = <Map<String, Object>>[];
    for (final (abi, optKey) in kBridgeAbis) {
      final src = File(_req(o, optKey));
      if (!src.existsSync()) {
        throw FormatException('Bridge APK not found for $abi: ${src.path}');
      }
      final name = bridgeAssetName(abi);
      final file = src.copySync('${out.path}/$name');
      final sha = (await sha256.bind(file.openRead()).first).toString();
      File('${file.path}.sha256').writeAsStringSync('$sha  $name\n');
      bridge.add({
        'name': name,
        'abi': abi,
        'url': assetUrl(repo, kBridgeTag, name),
        'size': file.lengthSync(),
        'sha256': sha,
      });
    }
    manifest['assets'] = bridge;
    manifest['package'] = kOldPackage;
    manifest['certificate'] = certificate;
  } else {
    final frozen = jsonDecode(
            File(_req(o, 'bridge-manifest')).readAsStringSync())
        as Map<String, dynamic>;
    final frozenAssets = frozen['assets'];
    if ((manifest['build'] as int) <= kBridgeBuild ||
        frozen['tag'] != kBridgeTag ||
        frozen['version'] != kBridgeVersion ||
        frozen['package'] != kOldPackage ||
        frozen['build'] != kBridgeBuild ||
        frozen['certificate'] != certificate ||
        frozenAssets is! List ||
        frozenAssets.length != kBridgeAbis.length) {
      throw const FormatException('Wrong bridge');
    }
    final byAbi = <String, Map<String, dynamic>>{};
    for (final raw in frozenAssets) {
      final asset = raw as Map<String, dynamic>;
      final abi = asset['abi'] as String?;
      if (abi == null ||
          asset['name'] != bridgeAssetName(abi) ||
          asset['url'] != assetUrl(repo, kBridgeTag, asset['name'] as String) ||
          (asset['size'] as int) <= 0 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(asset['sha256'] as String)) {
        throw const FormatException('Wrong bridge asset');
      }
      byAbi[abi] = asset;
    }
    // Attach the frozen bridge APKs + .sha256 siblings to every later release
    // too, verifying every copied file against the frozen manifest.
    for (final (abi, optKey) in kBridgeAbis) {
      final expected = byAbi[abi];
      if (expected == null) {
        throw FormatException('Missing frozen bridge asset for $abi');
      }
      final src = File(_req(o, optKey));
      if (!src.existsSync()) {
        throw FormatException('Frozen bridge APK missing for $abi: ${src.path}');
      }
      final name = bridgeAssetName(abi);
      final file = src.copySync('${out.path}/$name');
      final sha = (await sha256.bind(file.openRead()).first).toString();
      if (file.lengthSync() != expected['size'] || sha != expected['sha256']) {
        throw FormatException('Frozen bridge APK mismatch for $abi');
      }
      File('${file.path}.sha256').writeAsStringSync('$sha  $name\n');
    }
    manifest
      ..clear()
      ..addAll(frozen);
  }
  manifest['successor'] = app;
}
