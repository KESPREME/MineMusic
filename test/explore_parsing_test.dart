// `musicVideoType` and the artist's channel from each renderer, the account's
// home feed, and the chart filter Home and Explore share. The JSON is cut down
// from real answers.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

const _thumbs = {
  'thumbnails': [
    {'url': 'https://i.ytimg.com/vi/x/hq720.jpg', 'width': 800, 'height': 450}
  ]
};

Map<String, dynamic> _watch(String id, String type, {String? list}) => {
      'watchEndpoint': {
        'videoId': id,
        if (list != null) 'playlistId': list,
        'watchEndpointMusicSupportedConfigs': {
          'watchEndpointMusicConfig': {'musicVideoType': 'MUSIC_VIDEO_TYPE_$type'}
        },
      }
    };

Map<String, dynamic> _credit(String name, {String page = 'ARTIST'}) => {
      'text': name,
      'navigationEndpoint': {
        'browseEndpoint': {
          'browseId': 'UC0123456789',
          'browseEndpointContextSupportedConfigs': {
            'browseEndpointContextMusicConfig': {
              'pageType': 'MUSIC_PAGE_TYPE_$page'
            }
          },
        }
      },
    };

Map<String, dynamic> _panel(String id, String title, String type,
        {String page = 'ARTIST', String length = '3:08'}) =>
    {
      'videoId': id,
      'title': {
        'runs': [
          {'text': title}
        ]
      },
      'longBylineText': {
        'runs': [_credit('Arijit Singh', page: page)]
      },
      'thumbnail': _thumbs,
      'lengthText': {
        'runs': [
          {'text': length}
        ]
      },
      'navigationEndpoint': _watch(id, type),
    };

Map<String, dynamic> _row(String id, String title, String type,
        {String page = 'ARTIST'}) =>
    {
      'playlistItemData': {'videoId': id},
      'overlay': {
        'musicItemThumbnailOverlayRenderer': {
          'content': {
            'musicPlayButtonRenderer': {
              'playNavigationEndpoint': _watch(id, type)
            }
          }
        }
      },
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': title}
              ]
            }
          }
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [_credit('Britney Spears', page: page)]
            }
          }
        },
      ],
      'fixedColumns': [
        {
          'musicResponsiveListItemFixedColumnRenderer': {
            'text': {
              'runs': [
                {'text': '3:30'}
              ]
            }
          }
        }
      ],
      'thumbnail': {
        'musicThumbnailRenderer': {'thumbnail': _thumbs}
      },
    };

Map<String, dynamic> _card(String title, Map<String, dynamic> nav) => {
      'title': {
        'runs': [
          {'text': title}
        ]
      },
      'subtitle': {
        'runs': [
          {'text': 'Song'},
          {'text': ' • '},
          _credit('Aman')
        ]
      },
      'thumbnailRenderer': {
        'musicThumbnailRenderer': {'thumbnail': _thumbs}
      },
      'navigationEndpoint': nav,
    };

Map<String, dynamic> _mixCard(String browseId) => {
      'musicTwoRowItemRenderer': _card('Mix', {
        'browseEndpoint': {'browseId': browseId}
      })
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tube = InnerTubeService.withClient(
      MockClient((_) async => http.Response('{}', 200)));

  group('video type and artist channel', () {
    test('from a radio row', () {
      final track = tube.parsePanelRendererForTest(
          _panel('VAdGW7QDJiU', 'Chaleya', 'PODCAST_EPISODE'))!;
      expect(track.videoType, 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE');
      expect(track.artistChannel, isTrue);
      expect(track.durationMs, 188000);

      final upload = tube.parsePanelRendererForTest(
          _panel('abcdefghijk', 'Mix', 'OMV', page: 'USER_CHANNEL'))!;
      expect(upload.videoType, 'MUSIC_VIDEO_TYPE_OMV');
      expect(upload.artistChannel, isFalse);
    });

    test('from a playlist row', () {
      final track = tube.parseTrackFromRendererForTest(
          _row('abcdefghijk', 'Oops!...I Did It Again', 'OMV'))!;
      expect(track.videoType, 'MUSIC_VIDEO_TYPE_OMV');
      expect(track.artistChannel, isTrue);
    });

    test('from a card', () {
      final track = tube.parseTwoRowRendererForTest(
          _card('Jaadugari', _watch('abcdefghijk', 'ATV')))!;
      expect(track.videoType, 'MUSIC_VIDEO_TYPE_ATV');
      expect(track.artistChannel, isTrue);
    });

    test('is null when the answer names none', () {
      final track = tube.parsePanelRendererForTest(
          _panel('abcdefghijk', 'Song', 'ATV')..remove('navigationEndpoint'))!;
      expect(track.videoType, isNull);
    });

    test('survives being stored, and old stores still read', () {
      final track = tube.parsePanelRendererForTest(
          _panel('abcdefghijk', 'Song', 'ATV'))!;
      final back = Track.fromJson(
          jsonDecode(jsonEncode(track.toJson())) as Map<String, dynamic>);
      expect(back.videoType, track.videoType);
      expect(back.artistChannel, isTrue);

      final old = track.toJson()
        ..remove('videoType')
        ..remove('artistChannel');
      expect(Track.fromJson(old).videoType, isNull);
      expect(Track.fromJson(old).toJson().containsKey('videoType'), isFalse);
    });
  });

  test('the account home gives its songs and its own mixes', () {
    final home = tube.parseAccountHome({
      'contents': [
        {
          'musicCarouselShelfRenderer': {
            'contents': [
              {
                'musicResponsiveListItemRenderer':
                    _row('quickpick01', 'Quick pick', 'ATV')
              },
              {
                'musicTwoRowItemRenderer':
                    _card('Listen again', _watch('listenagain', 'ATV'))
              },
              _mixCard('VLRDTMAK5uy_supermix'),
              _mixCard('VLRDCLAK5uy_editorial'),
              _mixCard('MPREb_album'),
              {
                'musicTwoRowItemRenderer': _card('My Mix 1', {
                  'watchPlaylistEndpoint': {'playlistId': 'RDTMAK5uy_mymix1'}
                })
              },
              // The same song again, further down.
              {
                'musicResponsiveListItemRenderer':
                    _row('quickpick01', 'Quick pick', 'ATV')
              },
            ]
          }
        }
      ]
    });
    expect(home.songs.map((t) => t.id), ['quickpick01', 'listenagain']);
    expect(home.mixIds, ['RDTMAK5uy_supermix', 'RDTMAK5uy_mymix1']);
  });

  group('charts', () {
    Map<String, dynamic> chart(List<Map<String, dynamic>> rows) => {
          'contents': {
            'singleColumnBrowseResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {
                    'content': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicCarouselShelfRenderer': {
                              'contents': [
                                for (final r in rows)
                                  {'musicResponsiveListItemRenderer': r}
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        };

    Future<List<String>> trending(List<Map<String, dynamic>> rows) async {
      final service = InnerTubeService.withClient(MockClient((_) async =>
          http.Response.bytes(
              utf8.encode(jsonEncode(chart(rows))), 200,
              headers: {'content-type': 'application/json; charset=utf-8'})));
      return [for (final t in await service.getTrendingTracks()) t.trackName];
    }

    test('a teaser and a trailer are left out', () async {
      expect(
          await trending([
            _row('song0000001', 'FA FA FA', 'OMV'),
            _row('teaser00001', 'SPIRIT Pre-Teaser (Telugu): Rendu', 'UGC',
                page: 'USER_CHANNEL'),
            _row('trailer0001', 'Jawan | Official Trailer', 'OMV'),
            _row('song0000002', 'Trailer Trash', 'OMV'),
          ]),
          ['FA FA FA', 'Trailer Trash']);
    });

    test('a teaser near the top does not cost a song', () async {
      final service = InnerTubeService.withClient(MockClient((_) async =>
          http.Response.bytes(
              utf8.encode(jsonEncode(chart([
                _row('teaser00001', 'SPIRIT Pre-Teaser', 'UGC'),
                for (var i = 0; i < 5; i++) _row('song000000$i', 'Song $i', 'OMV'),
              ]))),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'})));
      expect(
          [
            for (final t in await service.getTrendingTracks(limit: 3))
              t.trackName
          ],
          ['Song 0', 'Song 1', 'Song 2']);
    });

    test('a chart of real songs is left whole', () async {
      final titles = [
        'FA FA FA',
        'Tu Mil Jaaye (From "KING")',
        'Daddy Cool - KING Version',
        'लसरलS राजा जी',
        'Starboy ft. Daft Punk (Official Video)',
        'KALYANI (Remix) (feat. Shreya Ghoshal)',
      ];
      expect(
          await trending([
            for (var i = 0; i < titles.length; i++)
              _row('song000000$i', titles[i], i.isEven ? 'OMV' : 'ATV'),
          ]),
          titles);
    });
  });
}
