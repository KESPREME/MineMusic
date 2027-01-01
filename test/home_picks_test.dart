import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/services/home/home_picks.dart';
import 'package:music_streaming_app/services/home/ytm_home_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_playback.dart';

Track _song(int n, String artist,
        {String? title,
        String? type = MusicQualityFilter.atv,
        bool? linked = true,
        int seconds = 180}) =>
    Track(
      id: 'row${n.toString().padLeft(8, '0')}',
      trackName: title ?? 'Song $n',
      artistName: artist,
      albumName: '',
      previewUrl: '',
      artistChannel: linked,
      videoType: type,
      duration: Duration(seconds: seconds),
    );

HomeSection _shelf(String title, List<Track> rows,
        {String source = 'native'}) =>
    HomeSection(
        id: title,
        title: title,
        presentation: HomePresentation.artworkRail,
        provenance: source,
        items: [
          for (final t in rows)
            HomeItem(
                id: t.id,
                videoId: t.id,
                title: t.trackName,
                subtitle: t.artistName,
                artworkUrl: '',
                contentType: HomeContentType.song,
                artistChannel: t.artistChannel,
                videoType: t.videoType,
                durationMs: t.durationMs),
        ]);

HomeFeed _feed(List<HomeSection> sections) =>
    HomeFeed(sections: sections, fetchedAt: DateTime(2026), source: 'ytm_home');

List<String> _ids(HomePicks picks) =>
    picks.quick.map((c) => c.track.id).toList();

class _Charts extends QuietInnerTube {
  Completer<HomeChart>? pending;
  @override
  Future<HomeChart> getHomeChart(
      {required String? country,
      List<String> languages = const [],
      int limit = 40}) async {
    if (pending != null && country == 'ZZ') return pending!.future;
    return (tracks: <Track>[], languageMatch: false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final local = [_song(1, 'North'), _song(2, 'West'), _song(3, 'East')];
  final regional = [
    _song(4, 'Valley', title: 'Summer dance'),
    _song(5, 'River', title: 'नया दिन'),
    _song(6, 'Hills', title: 'Vennela'),
  ];
  final world = [_song(7, 'Cloud'), _song(8, 'Mist')];

  test('the same first song in two raw shelves cannot take over both jobs', () {
    final feed = _feed([
      _shelf('Listen again', local),
      _shelf('Quick picks', [regional.first, _song(9, 'West')]),
      _shelf('Mixed for you', [_song(10, 'North')]),
      _shelf('Trending', regional, source: 'chart'),
      _shelf('New releases', [_song(11, 'West')]),
    ]);
    final result = HomePickSources.select(HomePickSources(
      day: 0,
      signedIn: true,
      shelves: feed.sections,
      regional: (tracks: regional, languageMatch: false),
      global: [...world, _song(12, 'West', title: 'Song 9 (Official Video)')],
    ));
    expect(
        _ids(result),
        containsAll(
            [local.first.id, _song(9, 'West').id, _song(10, 'North').id]));
    expect(_ids(result), isNot(contains(_song(11, 'West').id)));
    expect(_ids(result), isNot(contains(regional.first.id)));
    expect(result.trending, world);
    expect(
        result.trending
            .map((t) => t.id)
            .toSet()
            .intersection(_ids(result).toSet()),
        isEmpty);
    final shown = displayHome(feed, result.quick.map((c) => c.track).toList());
    expect(shown.sections.map((s) => s.title),
        ['Listen again', 'Quick picks', 'Mixed for you', 'New releases']);
    expect(shown.sections[1].items.map((t) => t.id), _ids(result));
  });

  test('only personal shelves can seed picks, even with no history', () {
    final result = HomePickSources.select(
        HomePickSources(day: 0, signedIn: true, global: world, shelves: [
      _shelf('Trending', regional),
      _shelf('Quick picks', regional, source: 'chart'),
      _shelf('Popular', regional),
    ]));
    expect(result.quick, isEmpty);
    expect(result.trending, world);
  });

  test(
      'listening and language both welcome regional music, including Latin titles',
      () {
    for (final language in [true, false]) {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: language ? [] : [_song(13, 'River'), _song(14, 'Hills')],
        regional: (tracks: regional, languageMatch: language),
        global: world,
      ));
      expect(result.trending, containsAll(regional.skip(1)));
      expect(result.trending.contains(regional.first), language);
    }
  });

  test('guest uses local plays and their radio, never the account or its mix',
      () {
    final result = HomePickSources.select(HomePickSources(
      day: 0,
      signedIn: false,
      history: local,
      related: [_song(12, 'North')],
      shelves: [_shelf('Listen again', regional)],
      mix: regional,
      global: world,
    ));
    expect(_ids(result).toSet(),
        {...local.map((t) => t.id), _song(12, 'North').id});
    final cold = HomePickSources.select(HomePickSources(
        day: 0, signedIn: false, global: world, previous: result));
    expect(cold.quick, isEmpty);
    expect(cold.trending, world);
  });

  test('rejects unsafe rows at every entry, including known and liked songs',
      () {
    final bad = [
      _song(15, 'North', type: MusicQualityFilter.ugc),
      _song(16, 'West', type: MusicQualityFilter.omv, linked: false),
      _song(17, 'East', seconds: 12),
      _song(18, 'East', seconds: 3600),
      _song(19, 'North', type: MusicQualityFilter.podcast),
      _song(20, 'West', title: 'Song (slowed + reverb)'),
      _song(21, 'East', type: 'OTHER'),
      _song(22, 'Unknown Artist'),
    ];
    final result = HomePickSources.select(HomePickSources(
      day: 0,
      signedIn: true,
      history: bad,
      likes: bad,
      mix: bad,
      global: [
        ...bad,
        _song(23, 'Uploader', type: null, linked: null),
        world.first
      ],
      shelves: [_shelf('Quick picks', bad)],
    ));
    expect(result.quick, isEmpty);
    expect(result.trending, [world.first]);
  });

  test('stable on the same day, rotates on a new day, caps the lead artist',
      () {
    HomePicks pick(int day) => HomePickSources.select(HomePickSources(
          day: day,
          signedIn: true,
          history: local,
          mix: [
            for (var i = 30; i < 42; i++) _song(i, 'North, Guest $i'),
          ],
          global: [for (var i = 42; i < 54; i++) _song(i, 'Guest, Act $i')],
        ));
    final first = pick(1);
    expect(_ids(first), _ids(pick(1)));
    expect(_ids(first), isNot(_ids(pick(2))));
    expect(first.quick.where((c) => c.track.artistName.startsWith('North')),
        hasLength(2));
    expect(first.trending, hasLength(2));
    expect(first.trending.first.id, isNot(pick(2).trending.first.id));
  });

  test('an empty response retains both shelves and legacy caches are invalid',
      () {
    final good = HomePickSources.select(
        HomePickSources(day: 0, signedIn: true, mix: local, global: world));
    final saved = HomePicks.decode(good.encode());
    final empty = HomePickSources.select(
        HomePickSources(day: 1, signedIn: true, previous: saved));
    expect(_ids(empty), _ids(good));
    expect(empty.trending.map((t) => t.id), world.map((t) => t.id));
    expect(empty.trending.first.length, const Duration(minutes: 3));
    expect(HomeFeed.fromJson(_feed([]).toJson()..['schema'] = 6), isNull);
  });

  test('Home parses release links, fixed duration and a personal mix endpoint',
      () async {
    final source = YouTubeMusicHomeSource(_Charts());
    final parsed = await source.parseResponse({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicShelfRenderer': {
                          'title': {
                            'runs': [
                              {'text': 'Mixed for you'}
                            ]
                          },
                          'contents': [
                            {
                              'musicTwoRowItemRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Mix'}
                                  ]
                                },
                                'navigationEndpoint': {
                                  'watchPlaylistEndpoint': {
                                    'playlistId': 'RDpersonal'
                                  }
                                },
                              }
                            },
                            {
                              'musicResponsiveListItemRenderer': {
                                'playlistItemData': {'videoId': 'row00000001'},
                                'flexColumns': [
                                  for (final text in [
                                    'A song',
                                    'The Band',
                                    'A release'
                                  ])
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                        'text': {
                                          'runs': [
                                            {
                                              'text': text,
                                              if (text == 'A release')
                                                'navigationEndpoint': {
                                                  'browseEndpoint': {
                                                    'browseId': 'MPREbrelease'
                                                  }
                                                }
                                            }
                                          ]
                                        }
                                      }
                                    },
                                ],
                                'fixedColumns': [
                                  {
                                    'musicResponsiveListItemFixedColumnRenderer':
                                        {
                                      'text': {
                                        'runs': [
                                          {'text': '0:20'}
                                        ]
                                      }
                                    }
                                  }
                                ],
                              }
                            },
                          ],
                        }
                      },
                    ]
                  }
                }
              }
            },
          ]
        }
      },
    });
    final feed = HomeFeed.fromJson(parsed!.toJson())!;
    expect(personalMix(feed), 'RDpersonal');
    expect(feed.sections.single.items.last.durationMs, 20000);
    expect(feed.sections.single.items.last.albumId, 'MPREbrelease');
    expect(
        HomePickSources.select(HomePickSources(
          day: 0,
          signedIn: true,
          shelves: feed.sections,
        )).quick,
        isEmpty);
  });

  test('a signed-in switch clears both lists and drops a late chart', () async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    final auth = AuthService();
    await auth.saveCookies({'SAPISID': 'fixture_a'});
    final tube = _Charts();
    final p = MusicProvider(audioService: FakeAudio(), innerTubeService: tube);
    addTearDown(() async {
      p.dispose();
      await auth.logout();
    });
    await settle(400);
    p.debugPublishHomeFeed(_feed([_shelf('Quick picks', local)]));
    tube.pending = Completer<HomeChart>()
      ..complete((tracks: world, languageMatch: false));
    await p.fetchTrendingTracks(forceRefresh: true);
    expect(p.quickPicks, isNotEmpty);
    expect(p.trendingTracks, isNotEmpty);
    final first = auth.identityKey;
    final held = tube.pending = Completer<HomeChart>();
    final late = p.fetchTrendingTracks(forceRefresh: true);
    tube.pending = null;
    await auth.saveCookies({'SAPISID': 'fixture_b'});
    expect(auth.identityKey, isNot(first));
    held.complete((tracks: regional, languageMatch: false));
    await late;
    await settle(100);
    expect(p.quickPicks, isEmpty);
    expect(p.fullTrendingTracks, isEmpty);
    expect(p.homeFeed, isNull);
    p.debugPublishHomeFeed(_feed([_shelf('Quick picks', regional)]));
    await waitUntil(() => p.quickPicks.isNotEmpty, 'the second account');
    await settle(100);
    final second = auth.identityKey;
    final prefs = await SharedPreferences.getInstance();
    Iterable<String> saved() => prefs.getKeys().where((k) =>
        k.startsWith('home_') && (k.contains(first) || k.contains(second)));
    expect(saved(), isNotEmpty);
    await auth.logout();
    await settle(100);
    expect(saved(), isEmpty, reason: 'signing out leaves no account Home');
    expect(p.quickPicks, isEmpty);
    expect(p.fullTrendingTracks, isEmpty);
  });

  test('an offline restart restores the last good chart for this guest',
      () async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    final tube = _Charts();
    final p = MusicProvider(audioService: FakeAudio(), innerTubeService: tube);
    await settle(400);
    tube.pending = Completer<HomeChart>()
      ..complete((tracks: world, languageMatch: false));
    await p.fetchTrendingTracks(forceRefresh: true);
    final expected = p.fullTrendingTracks.map((t) => t.id).toList();
    expect(expected, hasLength(2));
    p.dispose();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('offlineMode', true);
    await prefs.setBool('userManuallySetOffline', true);
    final offline =
        MusicProvider(audioService: FakeAudio(), innerTubeService: _Charts());
    addTearDown(offline.dispose);
    await waitUntil(() => offline.trendingTracks.isNotEmpty, 'cached chart');
    expect(offline.fullTrendingTracks.map((t) => t.id), expected);
    expect(offline.quickPicks, isEmpty);
  });

  test('offline startup can use local plays without a feed or charts',
      () async {
    SharedPreferences.setMockInitialValues({
      'recentlyPlayed': jsonEncode(local.map((t) => t.toJson()).toList()),
      'offlineMode': true,
      'userManuallySetOffline': true,
    });
    mockPlaybackChannels();
    final p =
        MusicProvider(audioService: FakeAudio(), innerTubeService: _Charts());
    addTearDown(p.dispose);
    await waitUntil(() => p.quickPicks.isNotEmpty, 'offline selection');
    expect(
        p.quickPicks.map((t) => t.id).toSet(), local.map((t) => t.id).toSet());
    expect(p.trendingTracks, isEmpty);
  });
}
