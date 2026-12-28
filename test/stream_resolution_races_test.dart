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

  test('a resolve from before clearCache is not cached or shared after it',
      () async {
    final answers = <Completer<LegResult?>>[];
    final service = StreamResolutionService(
      legs: [
        (_) {
          answers.add(Completer<LegResult?>());
          return answers.last.future;
        }
      ],
      validate: (_, __) async => true,
    );
    const request = ResolveRequest(videoId: 'a');

    final old = service.resolve(request);
    service.clearCache(); // sign-in or sign-out
    final fresh = service.resolve(request);
    expect(answers, hasLength(2), reason: 'the old session\'s resolve is not shared');

    answers[1].complete(const LegResult(url: 'new', source: 'x'));
    await fresh;
    answers[0].complete(const LegResult(url: 'old', source: 'x'));
    await old;

    expect(service.cachedUrlFor('a')?.url, 'new');
  });
}
