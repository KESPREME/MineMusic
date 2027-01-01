// InnerTube requests against a server that misbehaves: it takes the call and
// says nothing, fails, or answers with nothing in it.

import 'dart:async';
import 'dart:convert';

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

  Map<String, dynamic> page(List<Object> shelves) => {
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {'contents': shelves}
                  }
                }
              }
            ]
          }
        }
      };
  Map<String, dynamic> card(String id, String title) => {
        'musicTwoRowItemRenderer': {
          'title': {
            'runs': [
              {'text': title}
            ]
          },
          'subtitle': {
            'runs': [
              {'text': 'Playlist'},
              {'text': ' • '},
              {'text': 'YouTube Music'}
            ]
          },
          'navigationEndpoint': {
            'browseEndpoint': {'browseId': id}
          },
        }
      };

  http.Response playlist(String title, String song) {
    final data = page([
      {'musicPlaylistShelfRenderer': {'contents': [
        {'musicResponsiveListItemRenderer': {
          'playlistItemData': {'videoId': 'song0000001'},
          'flexColumns': [
            for (final text in [song, 'The Band'])
              {'musicResponsiveListItemFlexColumnRenderer': {
                'text': {'runs': [{'text': text}]}
              }}
          ],
        }}
      ]}}
    ]);
    data['header'] = {'musicResponsiveHeaderRenderer': {
      'title': {'runs': [{'text': title}]}
    }};
    return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
  }

  test('a verified world song chart needs just one request', () async {
    final asked = <String>[];
    final tube = InnerTubeService.withClient(MockClient((request) async {
      final body = jsonDecode(request.body);
      asked.add(body['browseId']);
      expect(body['context']['client'].containsKey('gl'), isFalse);
      expect(body['context']['client']['hl'], 'en');
      return playlist('Top 100 Songs Global', 'World');
    }));
    final global = await tube.getHomeChart(country: 'ZZ');
    expect(asked, hasLength(1));
    expect(global.songs.single.trackName, 'World');
    expect(global.videos, isEmpty);
  });

  test('a changed playlist title falls back to the world chart picker', () async {
    final asked = <String>[];
    final tube = InnerTubeService.withClient(MockClient((request) async {
      final body = jsonDecode(request.body);
      final id = body['browseId'];
      asked.add(id);
      if (id == 'FEmusic_charts') {
        expect(body['context']['client'].containsKey('gl'), isFalse);
        expect(body['formData']['selectedValues'].single, 'ZZ');
        return http.Response.bytes(utf8.encode(jsonEncode(page([
          {'musicCarouselShelfRenderer': {'contents': [
            card('VLraw', 'Daily Top Music Videos - Global'),
            card('VLworld', 'Top 100 Songs Global'),
          ]}},
        ]))), 200);
      }
      return id == 'VLworld'
          ? playlist('Top 100 Songs Global', 'World')
          : playlist('Top 100 Songs India', 'Wrong market');
    }));
    final global = await tube.getHomeChart(country: 'ZZ');
    expect(asked.skip(1), ['FEmusic_charts', 'VLworld']);
    expect(global.songs.single.trackName, 'World');
  });

  test('the regional song list, daily videos and only matching languages load',
      () async {
    final asked = <String>[];
    final tube = InnerTubeService.withClient(MockClient((request) async {
      final body = jsonDecode(request.body);
      final id = body['browseId'];
      asked.add(id);
      if (id == 'FEmusic_charts') {
        expect(body['formData']['selectedValues'].single, 'IN');
        return http.Response.bytes(utf8.encode(jsonEncode(page([
          {'musicCarouselShelfRenderer': {'contents': [
            card('VLraw', 'Trending 20 India'),
            card('VLweekly', 'Top 100 Music Videos India'),
            card('VLdaily', 'Daily Top Music Videos - India'),
            card('VLlanguage', 'Top Weekly Videos Bhojpuri'),
            card('VLother', 'Top Weekly Videos Hindi'),
          ]}},
        ]))), 200);
      }
      return playlist('Top 100 Songs India', id);
    }));
    final local = await tube.getHomeChart(
        country: 'IN', languages: ['English', 'Bhojpuri']);
    expect(asked, hasLength(4));
    expect(local.songs, hasLength(1));
    expect(local.videos.single.trackName, 'VLdaily');
    expect(local.languages.single.single.trackName, 'VLlanguage');
  });

  test('a server ignoring the world picker cannot return a local playlist', () async {
    final tube = InnerTubeService.withClient(MockClient((_) async =>
        http.Response.bytes(utf8.encode(jsonEncode(page([
          {'musicCarouselShelfRenderer': {'contents': [
            card('VLlocal', 'Top 100 Songs Local')
          ]}},
        ]))), 200)));
    expect((await tube.getHomeChart(country: 'ZZ')).preferred, isEmpty);
  });

  test('charts that list only playlists open the first one', () async {
    final asked = <String>[];
    final tube = InnerTubeService.withClient(MockClient((request) async {
      final id = (jsonDecode(request.body) as Map)['browseId'] as String;
      asked.add(id);
      return http.Response(
          jsonEncode(id == 'FEmusic_charts'
              ? page([
                  {
                    'musicCarouselShelfRenderer': {
                      'contents': [card('VLone', 'Trending 20'), card('VLtwo', 'Top')]
                    }
                  }
                ])
              : {}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));

    await tube.getTrendingTracks();

    expect(asked, ['FEmusic_charts', 'VLone']);
  });

  test('moods are read, and one is asked for by its own page', () async {
    final asked = <Map<String, dynamic>>[];
    final tube = InnerTubeService.withClient(MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      asked.add(body);
      return http.Response(
          jsonEncode(body['params'] == null
              ? page([
                  {
                    'gridRenderer': {
                      'items': [
                        {
                          'musicNavigationButtonRenderer': {
                            'buttonText': {
                              'runs': [
                                {'text': 'Chill'}
                              ]
                            },
                            'clickCommand': {
                              'browseEndpoint': {
                                'browseId': 'FEmusic_moods_and_genres_category',
                                'params': 'abc'
                              }
                            },
                          }
                        }
                      ]
                    }
                  }
                ])
              : page([
                  {
                    'musicCarouselShelfRenderer': {
                      'contents': [card('VLcalm', 'Calm')]
                    }
                  }
                ])),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));

    final mood = (await tube.getMoodsAndGenres()).single;
    expect((mood.title, mood.params), ('Chill', 'abc'));

    final held = await tube.getMoodTracks(mood.params);
    expect(asked.last['browseId'], 'FEmusic_moods_and_genres_category');
    expect(held.single.id, 'VLcalm');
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
