// A resolve that never answers, and one that answers after the session changed.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';

void main() {
  test('a host that never answers the validation does not hang the resolve',
      () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() async {
      for (final s in held) {
        s.destroy();
      }
      await silent.close();
    });
    final service = StreamResolutionService(legs: [
      (_) async => LegResult(
          url: 'http://127.0.0.1:${silent.port}/a', source: 'silent'),
    ]);

    final got = await service
        .resolve(const ResolveRequest(videoId: 'a'))
        .timeout(const Duration(seconds: 12));

    expect(got, isNull);
  });
}
