// InnerTube requests against a server that misbehaves: it takes the call and
// says nothing, fails, or answers with nothing in it.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

InnerTubeService _silent() => InnerTubeService.withClient(
      MockClient.streaming((request, body) => Completer<http.StreamedResponse>().future),
      timeout: const Duration(milliseconds: 100),
    );

/// Headers, then a body that stops half way.
InnerTubeService _stalls() => InnerTubeService.withClient(
      MockClient.streaming((request, body) async {
        final half = StreamController<List<int>>()..add('{"a":'.codeUnits);
        return http.StreamedResponse(half.stream, 200);
      }),
      timeout: const Duration(milliseconds: 100),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Matcher timesOut = throwsA(isA<TimeoutException>());

  test('a search nobody answers gives up', () async {
    await expectLater(_silent().searchSongs('x'), timesOut);
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('a search whose answer stops half way gives up', () async {
    await expectLater(_stalls().searchSongs('x'), timesOut);
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('radio gives up and reports nothing to play', () async {
    expect(await _silent().getRadioTracks('abcdefghijk'), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('charts nobody answers are a failure, not an empty chart', () async {
    await expectLater(_silent().getTrendingTracks(), timesOut);
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('charts that fail are a failure, not an empty chart', () async {
    final tube = InnerTubeService.withClient(
        MockClient((_) async => http.Response('nope', 500)));
    await expectLater(tube.getTrendingTracks(), throwsException);
  });

  test('an empty new-releases answer is asked again next time', () async {
    var calls = 0;
    final tube = InnerTubeService.withClient(MockClient((_) async {
      calls++;
      return http.Response('{}', 200);
    }));

    expect(await tube.getNewReleases(), isEmpty);
    expect(await tube.getNewReleases(), isEmpty);

    expect(calls, 2);
  });

  // The lyric race asks for a transcript in widget tests, on their fake clock.
  testWidgets('a request finishes under a widget test\'s clock', (tester) async {
    var done = false;
    unawaited(InnerTubeService.instance
        .getTranscript('abcdefghijk')
        .whenComplete(() => done = true));
    for (var i = 0; i < 10 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done, isTrue);
  });
}
