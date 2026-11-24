import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_model_store.dart';
import 'package:music_streaming_app/services/transition/beat_models.dart';

/// The facade the provider holds: where there is no network there is no source, and nothing is
/// fetched until AutoMix is the chosen style.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('beatmodels'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('off Android: no source, check() does nothing', () async {
    var asked = 0;
    final m = BeatModels.create(
      wanted: () => true,
      networkOk: () async {
        asked++;
        return true;
      },
      directory: () async => dir,
      supported: false,
    );
    expect(m.supported, isFalse);
    expect(m.source, isNull);
    m.check(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, 0);
    expect(m.store.state.value.phase, BeatModelPhase.missing);
    m.dispose();
  });

  test('on Android with AutoMix not chosen: a source exists, nothing is fetched, the rules are not asked',
      () async {
    var asked = 0;
    final m = BeatModels.create(
      wanted: () => false,
      networkOk: () async {
        asked++;
        return true;
      },
      thermalSevere: () async => false,
      directory: () async => dir,
      supported: true,
    );
    expect(m.source, isNotNull);
    expect(m.source!.isReady, isFalse);
    m.check(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(m.store.state.value.why, 'off');
    expect(asked, 0);
    expect(Directory(dir.path).listSync(), isEmpty);
    m.dispose();
  });

  test('a model already on disk is found by the first check, and the source is then ready', () async {
    for (final f in BeatModelSpec.files) {
      final file = File('${dir.path}/${f.name}')..createSync(recursive: true);
      final raf = file.openSync(mode: FileMode.write)..truncateSync(f.bytes);
      raf.closeSync();
    }
    final m = BeatModels.create(
      wanted: () => false,
      networkOk: () async => false,
      thermalSevere: () async => false,
      directory: () async => dir,
      supported: true,
    );
    expect(m.source!.isReady, isFalse);
    m.check();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(m.store.isReady, isTrue);
    expect(m.source!.isReady, isTrue);
    m.dispose();
  });
}
