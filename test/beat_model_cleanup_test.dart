import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_model_cleanup.dart';

/// Old installs hold ~15 MB of a model the app no longer uses. The cleanup removes what that
/// download wrote and nothing else.
void main() {
  late Directory support;
  late Directory dir;
  setUp(() {
    support = Directory.systemTemp.createTempSync('beatcleanup');
    dir = Directory('${support.path}/beat_this');
  });
  tearDown(() => support.deleteSync(recursive: true));

  void put(String name) => File('${dir.path}/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync('x');

  Future<void> clean() => removeDownloadedBeatModel(support: () async => support);

  const written = <String>[
    'logmel.onnx',
    'logmel.onnx.part',
    'beat_this_small0.onnx',
    'beat_this_small0.onnx.part',
  ];

  test('the downloaded files and the emptied folder are deleted', () async {
    written.forEach(put);
    await clean();
    expect(dir.existsSync(), isFalse);
    expect(support.existsSync(), isTrue);
  });

  test('a file the download did not write survives, and so does the folder', () async {
    written.forEach(put);
    put('mine.txt');
    put('other.part');
    await clean();
    expect(dir.listSync().map((e) => e.uri.pathSegments.last).toSet(), {'mine.txt', 'other.part'});
  });

  test('no folder: nothing is created, and it can run again', () async {
    await clean();
    await clean();
    expect(dir.existsSync(), isFalse);
  });

  test('best effort: no support folder to be had is not an error', () async {
    await removeDownloadedBeatModel(support: () async => throw StateError('no plugin'));
  });
}
