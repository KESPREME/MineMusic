// YouTube's own two sources in the lookup: where the Lyrics tab sits in the
// default order, and captions that really answer.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:music_streaming_app/services/lyrics/youtube_transcript_provider.dart';

import 'support/fake_lyrics_world.dart';

const _video = 'R-hYM3BqTbA';

Future<LyricsLookupResult> _lookup(FakeLyricsWorld w) => w.service.lookup(
      title: 'Song',
      artist: 'Artist',
      durationMs: 200000,
      videoId: _video,
    );

http.Response _json(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

Map<String, dynamic> _track(String language, {String? kind}) => {
      'baseUrl': 'https://www.youtube.com/api/timedtext?v=$_video'
          '&fmt=srv3&lang=$language${kind == null ? '' : '&kind=$kind'}',
      'languageCode': language,
      if (kind != null) 'kind': kind,
    };

Map<String, dynamic> _player(List<Map<String, dynamic>> tracks) => {
      'captions': {
        'playerCaptionsTracklistRenderer': {'captionTracks': tracks},
      },
    };

Map<String, dynamic> _event(int start, int duration, String text) => {
      'tStartMs': start,
      'dDurationMs': duration,
      'segs': [
        {'utf8': text},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('default order', () {
    const order = LyricsService.defaultProviderOrder;
    int at(LyricsProvider p) => order.indexOf(p);

    test('YouTube Music is below every word source, above the line ones', () {
      for (final p in order.where((p) => p.canWordSync)) {
        expect(at(p), lessThan(at(LyricsProvider.youtubeMusic)), reason: '$p');
      }
      expect(at(LyricsProvider.youtubeMusic),
          lessThan(at(LyricsProvider.kugou)));
      expect(at(LyricsProvider.youtubeMusic),
          lessThan(at(LyricsProvider.lrclib)));
    });

    test('its timed lines beat KuGou and LRCLIB', () async {
      final w = FakeLyricsWorld();
      w[LyricsProvider.youtubeMusic].reply(lineSyncedLines('video'));
      w[LyricsProvider.kugou].reply(lineSyncedLines('catalogue'));
      w.lrcLibAnswer = '[00:05.00]catalogue';

      expect((await _lookup(w)).provider, LyricsProvider.youtubeMusic);
    });

    test('its plain text is still the last resort', () async {
      final w = FakeLyricsWorld();
      w[LyricsProvider.youtubeMusic].reply(plainLines('video'));
      w[LyricsProvider.kugou].reply(plainLines('catalogue'));

      expect((await _lookup(w)).provider, LyricsProvider.kugou);
    });
  });

  group('YouTube captions', () {
    test('are asked by an ordinary lookup, about the playing video', () async {
      final w = FakeLyricsWorld();
      w[LyricsProvider.youtubeTranscript].reply(lineSyncedLines('captions'));

      final result = await _lookup(w);

      expect(w[LyricsProvider.youtubeTranscript].last!.args['videoId'], _video);
      expect(result.provider, LyricsProvider.youtubeTranscript);
    });

    test('come from the caption track the player names, anonymously', () async {
      final calls = <http.Request>[];
      final client = MockClient((request) async {
        calls.add(request);
        if (request.url.path.endsWith('/player')) {
          return _json(_player([_track('en'), _track('en', kind: 'asr')]));
        }
        return _json({
          'events': [
            _event(1360, 1680, '[\u266a\u266a\u266a]'),
            _event(18640, 4200, '\u266a first\nline \u266a'),
            _event(22640, 2000, 'second line'),
            {'tStartMs': 30000},
            _event(31000, 1000, '[Music]'),
          ],
        });
      });

      final lines = await YouTubeTranscriptProvider(client: client)
          .getLyrics(videoId: _video);

      expect(lines!.map((l) => (l.timeMs, l.endMs, l.text)), [
        // The first caption stays up past the second's start: it ends there.
        (18640, 22640, 'first line'),
        (22640, 24640, 'second line'),
      ]);
      expect(calls.first.url.host, 'www.youtube.com');
      expect(calls.last.url.queryParameters['fmt'], 'json3');
      expect(calls.last.url.queryParametersAll['fmt'], ['json3']);
      for (final call in calls) {
        expect(call.headers.containsKey('Cookie'), isFalse);
        expect(call.headers.containsKey('Authorization'), isFalse);
      }
    });

    String? address(List<Map<String, dynamic>> tracks) =>
        YouTubeTranscriptProvider.trackAddress(_player(tracks));

    test('are a person\'s, in the language that is sung', () {
      expect(
        address([_track('de'), _track('ja'), _track('ja', kind: 'asr')]),
        contains('lang=ja&fmt=json3'),
      );
      // Only a translation, or only speech recognition: not the lyrics.
      expect(address([_track('en'), _track('ja', kind: 'asr')]), isNull);
      expect(address([_track('en', kind: 'asr')]), isNull);
      // Nothing says which language is sung.
      expect(address([_track('de'), _track('en')]), isNull);
      expect(address([_track('en')]), isNotNull);
      expect(address(const []), isNull);
    });

    test('a video with no captions makes one request', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return _json({'playabilityStatus': {'status': 'OK'}});
      });
      final provider = YouTubeTranscriptProvider(client: client);

      expect(await provider.getLyrics(videoId: _video), isNull);
      expect(await provider.getLyrics(videoId: 'not-an-id'), isNull);
      expect(calls, 1);
    });
  });
}
