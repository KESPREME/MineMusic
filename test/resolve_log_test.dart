// One line in the log, release builds too, for every source that had no link:
// which one, the HTTP status and why. Never an address or the song's id.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';

void main() {
  late List<String> lines;
  late DebugPrintCallback print_;

  setUp(() {
    lines = [];
    print_ = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => lines.add(message ?? '');
  });

  tearDown(() => debugPrint = print_);

  test('each failed source says who, what status and why', () async {
    final service = StreamResolutionService(
      sources: [
        StreamSource('first', (r) async {
          throw const ResolveFailure('first', status: 400, reason: 'refused');
        }),
        StreamSource('second', (r) async {
          throw StateError('https://host.example/x?token=secret ${r.videoId}');
        }),
        StreamSource('third', (r) async => null),
      ],
    );

    final stream = await service.resolve(const ResolveRequest(
        videoId: 'secretsongid', title: 't', artist: 'a'));

    expect(stream, isNull);
    expect(
        lines,
        unorderedEquals([
          'StreamResolution: failed client=first status=400 reason=refused',
          'StreamResolution: failed client=second reason=StateError',
          'StreamResolution: failed client=third reason=no link',
        ]));
  });
}
