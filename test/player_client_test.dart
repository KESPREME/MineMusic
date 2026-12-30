// The player's own requests: the session id they carry, and what a refusal of
// it (rather than of the song) leads to.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';
import 'package:music_streaming_app/services/resolve_failure.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _video = 'abcdefghijk';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

http.Response _playable({String videoId = _video}) => _json({
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {'videoId': videoId},
      'streamingData': {
        'adaptiveFormats': [
          {
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 140000,
            'url': 'https://media.example/a?c=VISIONOS&clen=4000000',
          }
        ]
      },
    });

/// A player that refuses the ids in [bad] for every song.
class _Server {
  _Server({this.bad = const {}, this.verdict, this.visitorIdDown = false});

  final Set<String> bad;
  final Map<String, String>? verdict;
  final bool visitorIdDown;
  final List<String> paths = [];
  final List<String?> playerIds = [];
  final List<Uri> urls = [];
  var _handedOut = 0;

  InnerTubeService get service =>
      InnerTubeService.withClient(MockClient((request) async {
        urls.add(request.url);
        final path = request.url.path.split('/').last;
        paths.add(path);
        if (path == 'visitor_id') {
          if (visitorIdDown) return _json({}, 500);
          return _json({
            'responseContext': {'visitorData': 'fresh${++_handedOut}'}
          });
        }
        if (path == 'browse') {
          return _json({
            'responseContext': {'visitorData': 'from-browse'}
          });
        }
        final id = request.headers['X-Goog-Visitor-Id'];
        playerIds.add(id);
        if (bad.contains(id)) {
          return _json({
            'error': {'code': 400, 'message': 'Precondition check failed.'}
          }, 400);
        }
        if (verdict != null) {
          return _json({'playabilityStatus': verdict});
        }
        return _playable();
      }));

  int count(String path) => paths.where((p) => p == path).length;
}

Future<String> _vision(InnerTubeService tube) =>
    tube.clientAudioUrl(_video, YouTubeClientType.visionos);

Future<String?> _saved() async => (await SharedPreferences.getInstance())
    .getString(InnerTubeService.playbackVisitorPref);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a refused id is replaced and the song asked again', () async {
    final server = _Server(bad: {'fresh1'});
    final tube = server.service;

    expect(await _vision(tube), contains('media.example'));

    expect(server.playerIds, ['fresh1', 'fresh2']);
    await _settle();
    expect(await _saved(), 'fresh2', reason: 'the one that worked');
  });

  test('the id that worked serves the next start without a request for one',
      () async {
    SharedPreferences.setMockInitialValues(
        {InnerTubeService.playbackVisitorPref: 'kept'});
    final server = _Server();

    await _vision(server.service);

    expect(server.paths, ['player']);
    expect(server.playerIds, ['kept']);
  });

  test('a remembered id that is now refused is dropped, not used again',
      () async {
    SharedPreferences.setMockInitialValues(
        {InnerTubeService.playbackVisitorPref: 'stale'});
    final server = _Server(bad: {'stale'});
    final tube = server.service;

    await _vision(tube);
    await _vision(tube);

    expect(server.playerIds, ['stale', 'fresh1', 'fresh1']);
  });

  test('songs asked at once share one new id', () async {
    final server = _Server();
    final tube = server.service;

    await Future.wait([_vision(tube), _vision(tube), _vision(tube)]);

    expect(server.count('visitor_id'), 1);
  });

  test('a bot refusal is about the id too', () async {
    final server = _Server(verdict: {
      'status': 'LOGIN_REQUIRED',
      'reason': "Sign in to confirm you're not a bot",
    });

    await expectLater(_vision(server.service), throwsA(isA<ResolveFailure>()));

    expect(server.playerIds, ['fresh1', 'fresh2'],
        reason: 'one retry with a new id, no more');
  });

  test('a verdict on the song burns no ids', () async {
    final server = _Server(
        verdict: {'status': 'ERROR', 'reason': 'This video is unavailable'});

    await expectLater(
      _vision(server.service),
      throwsA(isA<ResolveFailure>()
          .having((f) => f.aboutTheSong, 'aboutTheSong', isTrue)),
    );

    expect(server.playerIds, ['fresh1']);
    expect(server.count('visitor_id'), 1);
  });

  test('an answer about another video is not that song', () async {
    final tube = InnerTubeService.withClient(MockClient((request) async =>
        request.url.path.endsWith('player')
            ? _playable(videoId: 'zzzzzzzzzzz')
            : _json({
                'responseContext': {'visitorData': 'v'}
              })));

    await expectLater(_vision(tube), throwsA(isA<ResolveFailure>()));
  });

  test('without the small endpoint the Home browse still gives an id',
      () async {
    final server = _Server(visitorIdDown: true);

    await _vision(server.service);

    expect(server.playerIds, ['from-browse']);
  });

  test('signing in or out forgets the remembered id', () async {
    final server = _Server();
    final tube = server.service;
    await _vision(tube);
    await _settle();
    expect(await _saved(), isNotNull);

    tube.resetSession();
    await _settle();

    expect(await _saved(), isNull);
    await _vision(tube);
    expect(server.playerIds.last, 'fresh2');
  });

  test('warming up gets an id and nothing else: no player JS, no token',
      () async {
    final server = _Server();

    await server.service.warmUp();

    expect(server.paths, ['visitor_id']);
  });
}
