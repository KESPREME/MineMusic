import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/home/home_charts.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:music_streaming_app/services/home/ytm_home_source.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

import 'support/fake_playback.dart';

Map<String, dynamic> _song(String id, String title) => {
      'musicTwoRowItemRenderer': {
        'title': {
          'runs': [
            {'text': title}
          ]
        },
        'subtitle': {
          'runs': [
            {'text': 'Some Artist'}
          ]
        },
        'navigationEndpoint': {
          'watchEndpoint': {'videoId': id}
        },
        'thumbnailRenderer': {
          'musicThumbnailRenderer': {
            'thumbnail': {
              'thumbnails': [
                {'url': 'https://lh3.googleusercontent.com/$id=w544-h544'}
              ]
            }
          }
        },
      }
    };

Map<String, dynamic> _shelf(String title, List<String> ids, {String? strapline}) => {
      'musicCarouselShelfRenderer': {
        'header': {
          'musicCarouselShelfBasicHeaderRenderer': {
            'title': {
              'runs': [
                {'text': title}
              ]
            },
            if (strapline != null)
              'strapline': {
                'runs': [
                  {'text': strapline}
                ]
              },
          }
        },
        'contents': [for (final id in ids) _song(id, 'Song $id')],
      }
    };

Map<String, dynamic> _json(Object o) => jsonDecode(jsonEncode(o)) as Map<String, dynamic>;

void main() {
  final source = YouTubeMusicHomeSource(InnerTubeService.instance);

  test('first page: strapline becomes the section subtitle; token recorded', () async {
    final feed = await source.parseResponse(_json({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      _shelf('Tame Impala', ['aaaaaaaaaa1', 'aaaaaaaaaa2'], strapline: 'Similar to'),
                      _shelf('Quick picks', ['bbbbbbbbbb1', 'bbbbbbbbbb2']),
                    ],
                    'continuations': [
                      {
                        'nextContinuationData': {'continuation': 'PAGE2'}
                      }
                    ],
                  }
                }
              }
            }
          ]
        }
      }
    }));
    expect(feed, isNotNull);
    expect(feed!.sections.first.title, 'Tame Impala');
    expect(feed.sections.first.sourceSubtitle, 'Similar to');
    expect(feed.sections[1].sourceSubtitle, isNull);
    expect(feed.continuationToken, 'PAGE2');
  });

  test('classic continuation page: shelves and the next token', () async {
    final page = await source.parseContinuation(_json({
      'continuationContents': {
        'sectionListContinuation': {
          'contents': [
            _shelf('Covers and remixes', ['ccccccccccc', 'ddddddddddd']),
            _shelf('From the community', ['eeeeeeeeeee', 'fffffffffff'],
                strapline: 'Playlists'),
          ],
          'continuations': [
            {
              'nextContinuationData': {'continuation': 'PAGE3'}
            }
          ],
        }
      }
    }));
    expect(page, isNotNull);
    expect(page!.sections.map((s) => s.title), ['Covers and remixes', 'From the community']);
    expect(page.sections[1].sourceSubtitle, 'Playlists');
    expect(page.continuationToken, 'PAGE3');
  });

  test('append-action continuation page (newer shape)', () async {
    final page = await source.parseContinuation(_json({
      'onResponseReceivedActions': [
        {
          'appendContinuationItemsAction': {
            'continuationItems': [
              _shelf('Indie', ['ggggggggggg', 'hhhhhhhhhhh']),
              {
                'continuationItemRenderer': {
                  'continuationEndpoint': {
                    'continuationCommand': {'token': 'PAGE4'}
                  }
                }
              },
            ]
          }
        }
      ]
    }));
    expect(page, isNotNull);
    expect(page!.sections.single.title, 'Indie');
    expect(page.continuationToken, 'PAGE4');
  });

  test('an unknown or empty page is null, never a crash', () async {
    expect(await source.parseContinuation({}), isNull);
    expect(
      await source.parseContinuation(_json({
        'continuationContents': {
          'sectionListContinuation': {'contents': []}
        }
      })),
      isNull,
    );
  });

  group('MusicProvider.loadMoreHome', () {
    late MusicProvider p;

    String vid(String prefix, int n) =>
        '$prefix${n.toString().padLeft(11 - prefix.length, '0')}';

    HomeItem item(String id, {String artist = 'The Weeknd', String? videoType = 'MUSIC_VIDEO_TYPE_ATV', bool? linked = true}) => HomeItem(
          id: id,
          videoId: id,
          title: 'Song $id',
          subtitle: artist,
          artworkUrl: 'https://x/$id.jpg',
          contentType: HomeContentType.song,
          artists: [artist],
          videoType: videoType,
          artistChannel: linked,
          durationMs: 180000,
        );
    HomeSection section(String title, List<String> ids, {List<String>? artists}) {
      final list = artists ??
          const ['The Weeknd', 'Dua Lipa', 'David Guetta', 'Tame Impala'];
      return HomeSection(
        id: '${title.toLowerCase()}:song',
        title: title,
        items: [
          for (var i = 0; i < ids.length; i++)
            item(ids[i], artist: list[i % list.length]),
        ],
        presentation: HomePresentation.artworkRail,
      );
    }
    HomeFeed feed(List<HomeSection> s, String? token) => HomeFeed(
          sections: s,
          fetchedAt: DateTime(2026),
          source: 'ytm_home',
          continuationToken: token,
        );

    Future<void> waitForFeed(bool Function(HomeFeed?) check) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!check(p.homeFeed)) {
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      mockPlaybackChannels();
      final ready = Completer<void>();
      final original = debugPrint;
      debugPrint = (msg, {wrapWidth}) {
        if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) {
          ready.complete();
        }
      };
      p = MusicProvider(
        audioService: FakeAudio(),
        innerTubeService: QuietInnerTube(),
      );
      await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      debugPrint = original;
      p.debugSetRecentlyPlayed([
        for (final (i, a) in const [
          'The Weeknd',
          'Dua Lipa',
          'David Guetta',
          'Tame Impala',
        ].indexed)
          Track(
            id: vid('hs', i + 1),
            trackName: 'Played $i',
            artistName: a,
            albumName: '',
            previewUrl: '',
            artistChannel: true,
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            duration: const Duration(minutes: 3),
          ),
      ]);
    });

    test('appends new shelves, keeps the next token, marks them as paged', () async {
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('qa', 1), vid('qa', 2), vid('qa', 3), vid('qa', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.length == 1);
      expect(p.canLoadMoreHome, isTrue);
      final asked = <String>[];
      p.debugFetchMoreHome = (t) async {
        asked.add(t);
        return feed([
          section('Covers and remixes', [vid('ca', 1), vid('ca', 2), vid('ca', 3), vid('ca', 4)]),
          section('New releases', [vid('za', 1), vid('za', 2), vid('za', 3), vid('za', 4)]), // same title: first wins
        ], 'T3');
      };
      await p.loadMoreHome();
      expect(asked, ['T2']);
      expect(p.homeFeed!.sections.map((s) => s.title), ['New releases', 'Covers and remixes']);
      expect(p.homeFeed!.continuationToken, 'T3');
      expect(p.homePagedSectionIds, {'covers and remixes:song'});
      expect(p.canLoadMoreHome, isTrue);
      expect(p.isLoadingMoreHome, isFalse);
    });

    test('continuation pages drop spam and short rows under 4 items', () async {
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('nb', 1), vid('nb', 2), vid('nb', 3), vid('nb', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.length == 1);
      p.debugFetchMoreHome = (t) async => feed([
            HomeSection(
              id: 'spam:song',
              title: 'Spam uploads',
              presentation: HomePresentation.artworkRail,
              items: [
                item(vid('sp', 1), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
                item(vid('sp', 2), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
                item(vid('sp', 3), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
                item(vid('sp', 4), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
              ],
            ),
            section('Too short', [vid('sh', 1), vid('sh', 2)],
                artists: const ['Unknown Regional', 'Unknown Regional 2']),
            section('Indie', [vid('in', 1), vid('in', 2), vid('in', 3), vid('in', 4)]),
          ], null);
      await p.loadMoreHome();
      expect(p.homeFeed!.sections.map((s) => s.title), ['New releases', 'Indie']);
      expect(p.homePagedSectionIds, contains('indie:song'));
    });

    test('a page that adds nothing stops paging for this feed', () async {
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('la', 1), vid('la', 2), vid('la', 3), vid('la', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.length == 1);
      var calls = 0;
      p.debugFetchMoreHome = (t) async {
        calls++;
        return feed([
          section('New releases', [vid('lb', 1), vid('lb', 2), vid('lb', 3), vid('lb', 4)]),
        ], 'T3');
      };
      await p.loadMoreHome();
      expect(p.canLoadMoreHome, isFalse);
      await p.loadMoreHome();
      expect(calls, 1);
      expect(p.homeFeed!.sections, hasLength(1));
    });

    test('a failed page stops; a new feed starts over', () async {
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('ma', 1), vid('ma', 2), vid('ma', 3), vid('ma', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.length == 1);
      p.debugFetchMoreHome = (t) async => throw Exception('offline');
      await p.loadMoreHome();
      expect(p.canLoadMoreHome, isFalse);
      expect(p.homeFeed!.sections, hasLength(1));

      p.debugPublishHomeFeed(feed([
        section('Daily discover', [vid('da', 1), vid('da', 2), vid('da', 3), vid('da', 4)]),
      ], 'T9'));
      await waitForFeed((f) => f?.sections.first.title == 'Daily discover');
      expect(p.canLoadMoreHome, isTrue);
      expect(p.homePagedSectionIds, isEmpty);
    });

    test('a page for a feed that was replaced mid-flight is dropped', () async {
      p.debugPublishHomeFeed(feed([
        section('Daily discover', [vid('ta', 1), vid('ta', 2), vid('ta', 3), vid('ta', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f?.sections.first.title == 'Daily discover');
      final gate = Completer<void>();
      p.debugFetchMoreHome = (t) async {
        await gate.future;
        return feed([
          section('Indie', [vid('ia', 1), vid('ia', 2), vid('ia', 3), vid('ia', 4)]),
        ], null);
      };
      final pending = p.loadMoreHome();
      expect(p.isLoadingMoreHome, isTrue);
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('na', 1), vid('na', 2), vid('na', 3), vid('na', 4)]),
      ], 'T5'));
      gate.complete();
      await pending;
      await waitForFeed((f) => f?.sections.first.title == 'New releases');
      expect(p.homeFeed!.sections.map((s) => s.title), ['New releases']);
      expect(p.isLoadingMoreHome, isFalse);
    });

    test(
        'item 2: page two keeps first page token in saved snapshot and preserves raw paged ids',
        () async {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k.startsWith('home_feed_snapshot_v8_')).toList()) {
        await prefs.remove(k);
      }
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('p1', 1), vid('p1', 2), vid('p1', 3), vid('p1', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.any((s) => s.title == 'New releases'));
      await Future<void>.delayed(const Duration(milliseconds: 80));

      p.debugFetchMoreHome = (t) async => feed([
            section('Indie', [vid('p2', 1), vid('p2', 2), vid('p2', 3), vid('p2', 4)]),
            section('Filtered out now', [vid('fx', 1), vid('fx', 2)],
                artists: const ['Unknown Regional', 'Unknown Regional 2']),
          ], 'T3');
      await p.loadMoreHome();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      // Raw paged id must stay tracked even if initially filtered out.
      expect(p.homePagedSectionIds, contains('filtered out now:song'));
      expect(p.homePagedSectionIds, contains('indie:song'));

      // Persisted first-page snapshot must carry page 1's token 'T2', not 'T3'.
      final snapKeys = prefs
          .getKeys()
          .where((k) => k.startsWith('home_feed_snapshot_v8_'))
          .toList();
      expect(snapKeys, isNotEmpty);
      final saved = HomeFeed.fromJson(
        jsonDecode(prefs.getString(snapKeys.first)!) as Map<String, dynamic>,
      );
      expect(saved, isNotNull);
      expect(saved!.continuationToken, 'T2');
    });

    test(
        'item 1: keeps last good rows when a refresh selection empties, and marks empty cold start exhausted',
        () async {
      // 1) Provider already showing good rows keeps them if a new selection yields 0 rows.
      p.debugPublishHomeFeed(feed([
        section('New releases', [vid('kg', 1), vid('kg', 2), vid('kg', 3), vid('kg', 4)]),
      ], 'T2'));
      await waitForFeed((f) => f != null && f.sections.any((s) => s.title == 'New releases'));
      final beforeIds = p.homeFeed!.sections.map((s) => s.id).toList();

      p.debugPublishHomeFeed(feed([
        HomeSection(
          id: 'all_spam:song',
          title: 'All spam',
          presentation: HomePresentation.artworkRail,
          items: [
            item(vid('s1', 1), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('s1', 2), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('s1', 3), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('s1', 4), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
          ],
        ),
      ], null));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(p.homeFeed, isNotNull,
          reason: 'must keep last good rows when refresh selection is empty');
      expect(p.homeFeed!.sections.map((s) => s.id), beforeIds);

      // 2) Fresh cold-start provider with no other content: raw feed starts
      // isHomeLoading=true until selection settles, then sets isHomeLoadExhausted=true
      // if zero rows survive.
      SharedPreferences.setMockInitialValues({});
      final cold = MusicProvider(
        audioService: FakeAudio(),
        innerTubeService: QuietInnerTube(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      cold.debugPublishHomeFeed(feed([
        HomeSection(
          id: 'cold_spam:song',
          title: 'All spam',
          presentation: HomePresentation.artworkRail,
          items: [
            item(vid('cs', 1), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('cs', 2), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('cs', 3), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
            item(vid('cs', 4), videoType: 'MUSIC_VIDEO_TYPE_UGC', linked: false),
          ],
        ),
      ], null));
      expect(cold.isHomeLoading, isTrue,
          reason: 'skeleton must stay visible until first selection settles');
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (cold.isHomeLoading && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(cold.isHomeLoading, isFalse);
      expect(cold.isHomeLoadExhausted, isTrue,
          reason: 'empty feed after selection must surface Retry');
      cold.dispose();
    });

    test(
        'item 3: preliminary selection while charts are loading does not overwrite saved snapshot',
        () async {
      final chartGate = Completer<HomeCharts>();
      final gatedInnerTube = _GatedChartsInnerTube(chartGate);
      SharedPreferences.setMockInitialValues({});
      final provider = MusicProvider(
        audioService: FakeAudio(),
        innerTubeService: gatedInnerTube,
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      provider.debugSetRecentlyPlayed([
        for (final (i, a) in const [
          'The Weeknd',
          'Dua Lipa',
          'David Guetta',
          'Tame Impala',
        ].indexed)
          Track(
            id: vid('g3', i + 1),
            trackName: 'Played $i',
            artistName: a,
            albumName: '',
            previewUrl: '',
            artistChannel: true,
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            duration: const Duration(minutes: 3),
          ),
      ]);

      // Start chart fetch (stays in flight -> checkingRegion / _loadingGlobal active).
      final chartFetch = provider.fetchTrendingTracks(forceRefresh: true);
      provider.debugPublishHomeFeed(feed([
        section('New releases', [vid('pr', 1), vid('pr', 2), vid('pr', 3), vid('pr', 4)]),
      ], 'T2'));
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final prefs = await SharedPreferences.getInstance();
      final beforeSettle = prefs
          .getKeys()
          .where((k) => k.startsWith('home_feed_snapshot_v8_'))
          .toList();
      expect(beforeSettle, isEmpty,
          reason: 'preliminary selection must not persist before charts settle');

      chartGate.complete(const HomeCharts());
      await chartFetch;
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final afterSettle = prefs
          .getKeys()
          .where((k) => k.startsWith('home_feed_snapshot_v8_'))
          .toList();
      expect(afterSettle, isNotEmpty,
          reason: 'settled selection persists the filtered first-page snapshot');
      provider.dispose();
    });

    test(
        'item A: offline or no-chart start keeps saved filtered fallback snapshot intact (never empty or shrunk)',
        () async {
      // Guest with western-pop history and a saved filtered fallback snapshot
      // on disk (New releases: 12, Music videos: 12) where 4 items are by
      // played artists and 8 items came from global/US charts when saved.
      final newRelItems = <HomeItem>[
        for (var i = 1; i <= 4; i++)
          item(vid('nr', i), artist: const ['The Weeknd', 'Dua Lipa', 'David Guetta', 'Tame Impala'][i - 1]),
        for (var i = 5; i <= 12; i++)
          item(vid('nr', i), artist: 'Chart Star $i'),
      ];
      final videoItems = <HomeItem>[
        for (var i = 1; i <= 12; i++)
          HomeItem(
            id: vid('mv', i),
            videoId: vid('mv', i),
            title: 'Video $i',
            subtitle: 'Video Star $i',
            artworkUrl: 'https://x/mv$i.jpg',
            contentType: HomeContentType.video,
            artists: ['Video Star $i'],
            videoType: 'MUSIC_VIDEO_TYPE_OMV',
            artistChannel: true,
            durationMs: 200000,
          ),
      ];
      final savedSnapshot = HomeFeed(
        sections: [
          HomeSection(
            id: 'new_releases:song',
            title: 'New releases',
            items: newRelItems,
            presentation: HomePresentation.grid,
            provenance: 'new_release',
          ),
          HomeSection(
            id: 'curated_music_videos:video',
            title: 'Music videos',
            items: videoItems,
            presentation: HomePresentation.videoRail,
            provenance: 'curated_videos',
          ),
        ],
        fetchedAt: DateTime.now(),
        source: 'fallback',
        filtered: true,
      );

      // 1) Pre-seed the saved filtered fallback snapshot on disk (as on a cold
      // start when the network test times out / offline) and verify loadHomeFeed
      // restores all 2x12 rows without showing "Couldn't load your Home".
      final locale = PlatformDispatcher.instance.locale.toString();
      final snapKey = 'home_feed_snapshot_v8_anon_primary_$locale';
      SharedPreferences.setMockInitialValues({
        snapKey: jsonEncode(savedSnapshot.toJson()),
      });
      final offlineProvider = MusicProvider(
        audioService: FakeAudio(),
        innerTubeService: QuietInnerTube(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      offlineProvider.debugSetRecentlyPlayed([
        for (final (i, a) in const [
          'The Weeknd',
          'Dua Lipa',
          'David Guetta',
          'Tame Impala',
        ].indexed)
          Track(
            id: vid('wh', i + 1),
            trackName: 'Played $i',
            artistName: a,
            albumName: '',
            previewUrl: '',
            artistChannel: true,
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            duration: const Duration(minutes: 3),
          ),
      ]);

      await offlineProvider.loadHomeFeed();
      await Future<void>.delayed(const Duration(milliseconds: 160));

      expect(offlineProvider.homeFeed, isNotNull);
      expect(offlineProvider.isHomeLoadExhausted, isFalse);
      // Must NOT wipe to empty AND must NOT shrink 2x12 down to 1x4!
      expect(offlineProvider.homeFeed!.sections.map((s) => s.title),
          ['New releases', 'Music videos']);
      expect(offlineProvider.homeFeed!.sections[0].items, hasLength(12));
      expect(offlineProvider.homeFeed!.sections[1].items, hasLength(12));

      // Disk snapshot must remain intact (never overwritten with a thinner pass).
      final prefs = await SharedPreferences.getInstance();
      final diskAfter = HomeFeed.fromJson(
        jsonDecode(prefs.getString(snapKey)!) as Map<String, dynamic>,
      );
      expect(diskAfter, isNotNull);
      expect(diskAfter!.sections, hasLength(2));
      expect(diskAfter.sections[0].items, hasLength(12));
      expect(diskAfter.sections[1].items, hasLength(12));
      offlineProvider.dispose();
    });

    test(
        'item C: detected connection country drives regional chart without extra requests',
        () async {
      final askedCountries = <String?>[];
      final spy = _CountryChartSpyInnerTube(askedCountries, detected: 'IN');
      SharedPreferences.setMockInitialValues({});
      final provider = MusicProvider(
        audioService: FakeAudio(),
        innerTubeService: spy,
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      provider.debugSetRecentlyPlayed([
        Track(
          id: vid('cc', 1),
          trackName: 'Blinding Lights',
          artistName: 'The Weeknd',
          albumName: '',
          previewUrl: '',
          artistChannel: true,
          videoType: 'MUSIC_VIDEO_TYPE_ATV',
          duration: const Duration(minutes: 3),
        ),
      ]);
      askedCountries.clear();

      await provider.fetchTrendingTracks(forceRefresh: true);
      expect(askedCountries, containsAll(['ZZ', 'IN', 'US']));
      expect(askedCountries, hasLength(3),
          reason: 'same 3 chart requests, using connection country IN');
      provider.dispose();
    });
  });
}

class _GatedChartsInnerTube extends QuietInnerTube {
  _GatedChartsInnerTube(this.gate);
  final Completer<HomeCharts> gate;

  @override
  Future<HomeCharts> getHomeChart({
    required String? country,
    List<String>? languages,
    bool includeCurrent = false,
  }) =>
      gate.future;
}

class _CountryChartSpyInnerTube extends QuietInnerTube {
  _CountryChartSpyInnerTube(this.askedCountries, {this.detected});
  final List<String?> askedCountries;
  final String? detected;

  @override
  String? get detectedCountry => detected;

  @override
  Future<HomeCharts> getHomeChart({
    required String? country,
    List<String>? languages,
    bool includeCurrent = false,
  }) async {
    askedCountries.add(country);
    return const HomeCharts();
  }
}