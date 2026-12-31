// Artist and album pages are now decoded and parsed in a background isolate and
// kept for a while. The `_expect` lists below are what the parse on the UI isolate
// gave for these answers.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

Map<String, dynamic> _runs(List<String> texts) => {
      'runs': [
        for (final t in texts) {'text': t}
      ]
    };

Map<String, dynamic> _linked(String text, String browseId) => {
      'text': text,
      'navigationEndpoint': {
        'browseEndpoint': {'browseId': browseId}
      },
    };

Map<String, dynamic> _thumb(String url) => {
      'musicThumbnailRenderer': {
        'thumbnail': {
          'thumbnails': [
            {'url': 'https://small.example/s'},
            {'url': url},
          ]
        }
      }
    };

Map<String, dynamic> _column(List<Map<String, dynamic>> runs) => {
      'musicResponsiveListItemFlexColumnRenderer': {
        'text': {'runs': runs}
      }
    };

Map<String, dynamic> _row(
  String id,
  String title, {
  List<Map<String, dynamic>>? credits,
  String duration = '3:45',
  bool explicit = false,
  bool picture = true,
}) =>
    {
      'musicResponsiveListItemRenderer': {
        'playlistItemData': {'videoId': id},
        if (picture)
          'thumbnail': _thumb('https://lh3.googleusercontent.com/$id=w60-h60-l90'),
        'flexColumns': [
          _column([
            {'text': title}
          ]),
          if (credits != null) _column(credits),
        ],
        'fixedColumns': [
          {
            'musicResponsiveListItemFixedColumnRenderer': {'text': _runs([duration])}
          }
        ],
        if (explicit)
          'badges': [
            {
              'musicInlineBadgeRenderer': {
                'icon': {'iconType': 'MUSIC_EXPLICIT_BADGE'}
              }
            }
          ],
      }
    };

Map<String, dynamic> _card(String title, String browseId, List<String> subtitle) => {
      'musicTwoRowItemRenderer': {
        'title': _runs([title]),
        'subtitle': _runs(subtitle),
        'navigationEndpoint': {
          'browseEndpoint': {'browseId': browseId}
        },
        'thumbnailRenderer': _thumb('https://lh3.googleusercontent.com/$browseId=w60-h60'),
      }
    };

Map<String, dynamic> _carousel(String title, List<Map<String, dynamic>> cards) => {
      'musicCarouselShelfRenderer': {
        'header': {
          'musicCarouselShelfBasicHeaderRenderer': {'title': _runs([title])}
        },
        'contents': cards,
      }
    };

Map<String, dynamic> _tabs(List<Map<String, dynamic>> sections) => {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {'contents': sections}
            }
          }
        }
      ]
    };

final _credits = [
  _linked('Béyoncé & Sons', 'UCartist'),
  {'text': ' • '},
  _linked('Señor Álbum 🎵', 'MPREb_x'),
];

final _artistJson = {
  'header': {
    'musicImmersiveHeaderRenderer': {
      'title': _runs(['Björk ', 'Trio']),
      'thumbnail': _thumb('https://lh3.googleusercontent.com/hero=w120-h80'),
      'subscriptionButton2': {
        'subscribeButtonRenderer': {'subscriberCountWithSubscribeText': _runs(['1.2M'])}
      },
      'monthlyListenerCount': _runs(['3M monthly listeners']),
    }
  },
  'contents': {
    'singleColumnBrowseResultsRenderer': _tabs([
      {
        'musicShelfRenderer': {
          'title': {
            'runs': [_linked('Top songs', 'VLOLAK_top')]
          },
          'contents': [_row('aaaaaaaaaaa', 'Landing only', credits: _credits)],
        }
      },
      _carousel('Albums', [
        _card('First', 'MPREb_1', ['Album', ' • ', '2019']),
        _card('Second', 'MPREb_2', ['Album', ' • ', '2021']),
      ]),
      _carousel('Videos', [_card('A video', 'MPREb_v', ['Video'])]),
      _carousel('Fans might also like', [_card('Someone', 'UCother', ['4M subscribers'])]),
      {
        'musicDescriptionShelfRenderer': {'description': _runs(['About them. ', 'Été.'])}
      },
    ])
  },
};

final _playlistJson = {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'secondaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicPlaylistShelfRenderer': {
                'contents': [
                  _row('bbbbbbbbbbb', 'Full one', credits: _credits, explicit: true),
                  _row('ccccccccccc', 'Full two (Explicit)', credits: _credits, duration: '1:02:03'),
                  _row('UCnotasong', 'A channel', credits: _credits),
                ]
              }
            }
          ]
        }
      }
    }
  }
};

final _albumJson = {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      ..._tabs([
        {
          'musicResponsiveHeaderRenderer': {
            'title': _runs(['Ágætis byrjun']),
            'straplineTextOne': {
              'runs': [_linked('Sigur Rós', 'UCsigur')]
            },
            'subtitle': _runs(['Album', ' • ', '1999']),
            'thumbnail': _thumb('https://lh3.googleusercontent.com/cover=w60-h60'),
            'description': {
              'musicDescriptionShelfRenderer': {'description': _runs(['A record.'])}
            },
          }
        }
      ]),
      'secondaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicShelfRenderer': {
                'contents': [
                  _row('ddddddddddd', 'Intro', duration: '1:36'),
                  _row('eeeeeeeeeee', 'Svefn-g-englar', duration: '10:04'),
                  _row('ddddddddddd', 'Intro again'),
                ]
              }
            },
            _carousel('Other versions', [
              _card('Ágætis byrjun', 'MPREb_dup', ['Album']),
              _card('Deluxe', 'MPREb_deluxe', ['Album', ' • ', '2019']),
              _card('Live', 'MPREb_live', ['EP']),
            ]),
          ]
        }
      },
    }
  }
};

/// The older header: the artist packed into the subtitle.
final _oldAlbumJson = {
  'header': {
    'musicDetailHeaderRenderer': {
      'title': _runs(['Old shape']),
      'subtitle': {
        'runs': [
          {'text': 'Single'},
          {'text': ' • '},
          _linked('The Band', 'UCband'),
          {'text': ' • '},
          {'text': '2004'},
        ]
      },
      'description': _runs(['Kept in the header.']),
    }
  },
  'contents': {
    'singleColumnBrowseResultsRenderer': _tabs([
      {
        'musicShelfRenderer': {
          'contents': [_row('fffffffffff', 'Only song')]
        }
      }
    ])
  },
};

String _track(Track t) =>
    '${t.id}|${t.trackName}|${t.artistName}|${t.albumName}|${t.albumArtUrl}|${t.durationMs}|${t.isExplicit}|${t.source}';

List<String> _shelves(List<DetailShelf> shelves) => [
      for (final s in shelves)
        for (final i in s.items) '${s.title}|${i.title}|${i.subtitle}|${i.browseId}|${i.imageUrl}|${i.type}',
    ];

List<Object?> _describeArtist(ArtistDetailData d) => [
      d.name,
      d.heroImageUrl,
      d.subscriberCountText,
      d.monthlyListenerCount,
      d.description,
      d.topSongs.map(_track).toList(),
      _shelves(d.shelves),
    ];

List<Object?> _describeAlbum(AlbumDetailData d) => [
      d.title,
      d.artistName,
      d.artistBrowseId,
      d.year,
      d.kind,
      d.trackCount,
      d.coverUrl,
      d.description,
      d.tracks.map(_track).toList(),
      _shelves(d.shelves),
    ];

http.Response _ok(Object json) => http.Response.bytes(utf8.encode(jsonEncode(json)), 200,
    headers: {'content-type': 'application/json; charset=UTF-8'});

/// The fixtures, by browse id; anything else is [_albumJson]. [asked] records
/// every request.
InnerTubeService _tube(List<String> asked, {http.Response? Function(String id)? answer}) =>
    InnerTubeService.withClient(MockClient((request) async {
      final id = (jsonDecode(request.body) as Map)['browseId'] as String;
      asked.add(id);
      return answer?.call(id) ??
          _ok(switch (id) {
            'UCartist' => _artistJson,
            'VLOLAK_top' => _playlistJson,
            'MPREb_old' => _oldAlbumJson,
            _ => _albumJson,
          });
    }));

const _expectArtist = [
  'Björk Trio',
  'https://lh3.googleusercontent.com/hero=w1200-h800',
  '1.2M subscribers',
  '3M monthly listeners',
  'About them. Été.',
  [
    'bbbbbbbbbbb|Full one|Béyoncé & Sons|Señor Álbum 🎵|https://lh3.googleusercontent.com/bbbbbbbbbbb=w500-h500-l90|225000|true|youtube',
    'ccccccccccc|Full two|Béyoncé & Sons|Señor Álbum 🎵|https://lh3.googleusercontent.com/ccccccccccc=w500-h500-l90|3723000|true|youtube',
  ],
  [
    'Albums|First|Album • 2019|MPREb_1|https://lh3.googleusercontent.com/MPREb_1=w500-h500|album',
    'Albums|Second|Album • 2021|MPREb_2|https://lh3.googleusercontent.com/MPREb_2=w500-h500|album',
    'Fans might also like|Someone|4M subscribers|UCother|https://lh3.googleusercontent.com/UCother=w500-h500|artist',
  ],
];

const _expectAlbum = [
  'Ágætis byrjun',
  'Sigur Rós',
  'UCsigur',
  '1999',
  'Album',
  2,
  'https://lh3.googleusercontent.com/cover=w800-h800',
  'A record.',
  [
    'ddddddddddd|Intro|Sigur Rós||https://lh3.googleusercontent.com/ddddddddddd=w500-h500-l90|96000|false|youtube',
    'eeeeeeeeeee|Svefn-g-englar|Sigur Rós||https://lh3.googleusercontent.com/eeeeeeeeeee=w500-h500-l90|604000|false|youtube',
  ],
  [
    'Other versions|Deluxe|Album  •  2019|MPREb_deluxe|https://lh3.googleusercontent.com/MPREb_deluxe=w500-h500|album',
    'Other versions|Live|EP|MPREb_live|https://lh3.googleusercontent.com/MPREb_live=w500-h500|single',
  ],
];

const _expectOldAlbum = [
  'Old shape',
  'The Band',
  'UCband',
  '2004',
  'Single',
  1,
  '',
  'Kept in the header.',
  [
    'fffffffffff|Only song|The Band||https://lh3.googleusercontent.com/fffffffffff=w500-h500-l90|225000|false|youtube',
  ],
  <Object?>[],
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the parse gives what it gave on the UI isolate', () {
    test('artist page, with its full top songs', () async {
      final data = await _tube([]).getArtistPageData('UCartist');
      expect(_describeArtist(data), _expectArtist);
    });

    test('a song list too slow to arrive costs the songs, not the page',
        () async {
      final tube = InnerTubeService.withClient(MockClient((request) async {
        final id = (jsonDecode(request.body) as Map)['browseId'] as String;
        if (id != 'UCartist') return Completer<http.Response>().future;
        return _ok(_artistJson);
      }), songListTimeout: const Duration(milliseconds: 100));
      final data = await tube
          .getArtistPageData('UCartist')
          .timeout(const Duration(seconds: 5));
      expect(data.heroImageUrl, _expectArtist[1]);
    });

    test('album page', () async {
      final data = await _tube([]).getAlbumPageData('MPREb_self');
      expect(_describeAlbum(data), _expectAlbum);
    });

    test('a song without a picture of its own has the album\'s', () async {
      final json = jsonDecode(jsonEncode(_albumJson)) as Map<String, dynamic>;
      json['more'] = [_row('fffffffffff', 'Bare', picture: false)];
      final data =
          await _tube([], answer: (_) => _ok(json)).getAlbumPageData('MPREb_bare');
      expect(data.tracks.last.albumArtUrl, data.coverUrl);
    });

    test('album page with the older header', () async {
      final data = await _tube([]).getAlbumPageData('MPREb_old');
      expect(_describeAlbum(data), _expectOldAlbum);
    });
  });

  group('the page cache', () {
    test('two calls that overlap make one request each', () async {
      final asked = <String>[];
      final tube = _tube(asked);

      final albums = await Future.wait([tube.getAlbumPageData('MPREb_self'), tube.getAlbumPageData('MPREb_self')]);
      final artists = await Future.wait([tube.getArtistPageData('UCartist'), tube.getArtistPageData('UCartist')]);

      expect(asked, ['MPREb_self', 'UCartist', 'VLOLAK_top']);
      expect(albums.map(_describeAlbum), [_expectAlbum, _expectAlbum]);
      expect(artists.map(_describeArtist), [_expectArtist, _expectArtist]);
    });

    test('a page opened again is not asked for again', () async {
      final asked = <String>[];
      final tube = _tube(asked);

      await tube.getAlbumPageData('MPREb_self');
      expect(_describeAlbum(await tube.getAlbumPageData('MPREb_self')), _expectAlbum);
      await tube.getArtistPageData('UCartist');
      expect(_describeArtist(await tube.getArtistPageData('UCartist')), _expectArtist);

      expect(asked, ['MPREb_self', 'UCartist', 'VLOLAK_top']);
    });

    test('what one caller does to its lists does not reach the next', () async {
      final tube = _tube([]);
      (await tube.getAlbumPageData('MPREb_self')).tracks.clear();
      (await tube.getArtistPageData('UCartist')).topSongs.clear();

      expect((await tube.getAlbumPageData('MPREb_self')).tracks, hasLength(2));
      expect((await tube.getArtistPageData('UCartist')).topSongs, hasLength(2));
    });

    test('an error is not kept', () async {
      var failing = true;
      final tube = _tube([], answer: (_) => failing ? http.Response('nope', 500) : null);

      expect((await tube.getAlbumPageData('MPREb_self')).tracks, isEmpty);
      expect((await tube.getArtistPageData('UCartist')).topSongs, isEmpty);
      failing = false;

      expect(_describeAlbum(await tube.getAlbumPageData('MPREb_self')), _expectAlbum);
      expect(_describeArtist(await tube.getArtistPageData('UCartist')), _expectArtist);
    });

    test('an empty page is not kept', () async {
      final asked = <String>[];
      final tube = _tube(asked, answer: (_) => _ok(<String, Object>{}));

      await tube.getAlbumPageData('MPREb_self');
      await tube.getAlbumPageData('MPREb_self');
      await tube.getArtistPageData('UCartist');
      await tube.getArtistPageData('UCartist');

      expect(asked, ['MPREb_self', 'MPREb_self', 'UCartist', 'UCartist']);
    });

    test('an artist page whose full song list failed is shown but not kept', () async {
      var failing = true;
      final tube = _tube([], answer: (id) => failing && id == 'VLOLAK_top' ? http.Response('nope', 500) : null);

      final first = await tube.getArtistPageData('UCartist');
      expect(first.topSongs.map((t) => t.trackName), ['Landing only']);
      failing = false;

      expect(_describeArtist(await tube.getArtistPageData('UCartist')), _expectArtist);
    });

    test('a change of session forgets the pages', () async {
      final asked = <String>[];
      final tube = _tube(asked);

      await tube.getAlbumPageData('MPREb_self');
      tube.resetSession();
      await tube.getAlbumPageData('MPREb_self');

      expect(asked, ['MPREb_self', 'MPREb_self']);
    });

    test('an answer for the old session is not kept for the new one', () async {
      final asked = <String>[];
      final gate = Completer<void>();
      final tube = InnerTubeService.withClient(MockClient((request) async {
        asked.add('page');
        if (asked.length == 1) await gate.future;
        return _ok(_albumJson);
      }));

      final old = tube.getAlbumPageData('MPREb_self');
      tube.resetSession();
      gate.complete();
      await old;
      await tube.getAlbumPageData('MPREb_self');

      expect(asked, hasLength(2));
    });

    test('a session cookie is part of what a page is kept under', () async {
      final asked = <String>[];
      final tube = _tube(asked);

      await tube.getAlbumPageData('MPREb_self');
      tube.cookie = 'SID=someone';
      await tube.getAlbumPageData('MPREb_self');

      expect(asked, hasLength(2));
    });

    test('24 pages are kept, the oldest going first', () async {
      final asked = <String>[];
      final tube = _tube(asked);
      for (var i = 0; i < 25; i++) {
        await tube.getAlbumPageData('MPREb_$i');
      }
      asked.clear();

      await tube.getAlbumPageData('MPREb_24');
      await tube.getAlbumPageData('MPREb_1');
      expect(asked, isEmpty);
      await tube.getAlbumPageData('MPREb_0');
      expect(asked, ['MPREb_0']);
    });
  });
}
