import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';
import 'package:music_streaming_app/services/home/home_charts.dart';
import 'package:music_streaming_app/services/home/home_composer.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/services/home/home_picks.dart';
import 'package:music_streaming_app/services/home/home_taste.dart';
import 'package:music_streaming_app/services/home/ytm_home_source.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

String _vid(int n) => 'trk${n.toString().padLeft(8, '0')}';

Track _song(
  int n,
  String artist, {
  String? title,
  String? type = MusicQualityFilter.atv,
  bool? linked = true,
  int seconds = 195,
}) =>
    Track(
      id: _vid(n),
      trackName: title ?? 'Track $n',
      artistName: artist,
      albumName: 'Album $n',
      previewUrl: '',
      artistChannel: linked,
      videoType: type,
      duration: Duration(seconds: seconds),
    );

HomeItem _songItem(
  int n,
  String artist, {
  String? title,
  String? type = MusicQualityFilter.atv,
  bool? linked = true,
  int seconds = 195,
}) =>
    HomeItem(
      id: _vid(n),
      videoId: _vid(n),
      title: title ?? 'Track $n',
      subtitle: artist,
      artworkUrl: 'https://img/$n.jpg',
      contentType: HomeContentType.song,
      artists: [artist],
      videoType: type,
      artistChannel: linked,
      durationMs: seconds * 1000,
    );

HomeItem _album(
  String id,
  String title,
  String artist, {
  List<String>? artists,
  bool? linked = true,
}) =>
    HomeItem(
      id: 'MPREb_$id',
      browseId: 'MPREb_$id',
      title: title,
      subtitle: artist.isEmpty ? 'Album' : 'Album • $artist',
      artworkUrl: 'https://img/$id.jpg',
      contentType: HomeContentType.album,
      artists: artists ?? (artist.isEmpty ? const [] : [artist]),
      artistChannel: linked,
    );

HomeItem _mix(
  String id,
  String title,
  String subtitle, {
  List<String> artists = const [],
  bool? linked = true,
}) =>
    HomeItem(
      id: 'VLRD_$id',
      browseId: 'VLRD_$id',
      title: title,
      subtitle: subtitle,
      artworkUrl: 'https://img/$id.jpg',
      contentType: HomeContentType.playlist,
      artists: artists,
      artistChannel: linked,
    );

HomeSection _shelf(
  String title,
  List<HomeItem> items, {
  String? strapline,
  String provenance = 'native',
}) =>
    HomeSection(
      id: '${title.toLowerCase()}:shelf',
      title: title,
      items: items,
      presentation: HomePresentation.artworkRail,
      sourceSubtitle: strapline,
      provenance: provenance,
    );

void main() {
  final westernHistory = [
    _song(1, 'The Weeknd', title: 'Blinding Lights'),
    _song(2, 'The Weeknd', title: 'Starboy'),
    _song(3, 'Dua Lipa', title: 'Levitating'),
    _song(4, 'Dua Lipa', title: 'Houdini'),
    _song(5, 'David Guetta', title: 'Titanium'),
    _song(6, 'David Guetta', title: 'Play Hard'),
  ];

  final hindiHistory = [
    _song(10, 'Arijit Singh', title: 'Kesariya'),
    _song(11, 'Arijit Singh', title: 'Tum Hi Ho'),
    _song(12, 'Pritam', title: 'Chaleya'),
    _song(13, 'Shreya Ghoshal', title: 'नया सवेरा'),
  ];

  final hindiChart = [
    _song(20, 'Arijit Singh', title: 'O Maahi'),
    _song(21, 'Pritam', title: 'Lutt Putt Gaya'),
    _song(22, 'Shreya Ghoshal', title: 'Ve Kamleya'),
    _song(23, 'Vishal Mishra', title: 'Pehle Bhi Main'),
  ];

  final regionalIndia = HomeCharts(
    songs: [
      ...hindiChart,
      _song(30, 'Pawan Singh', title: 'लॉलीपॉप'),
      _song(31, 'Khesari Lal', title: 'नया दिन'),
      _song(32, 'Sid Sriram', title: 'Vennela'),
    ],
    videos: [
      _song(33, 'Regional Star', title: 'Bangaaru Ravanamma',
          type: MusicQualityFilter.omv),
    ],
    manyLanguages: true,
  );

  final outsideUs = HomeCharts(
    current: [
      _song(40, 'SZA', title: 'Saturn', type: MusicQualityFilter.omv),
      _song(41, 'Sabrina Carpenter', title: 'Espresso',
          type: MusicQualityFilter.omv),
      _song(42, 'Billie Eilish', title: 'Lunch', type: MusicQualityFilter.omv),
      _song(43, 'Charli XCX', title: '360', type: MusicQualityFilter.omv),
    ],
    songs: [
      _song(44, 'The Weeknd', title: 'Timeless'),
      _song(45, 'Dua Lipa', title: 'Training Season'),
      _song(46, 'Taylor Swift', title: 'Fortnight'),
      _song(47, 'Post Malone', title: 'Circles'),
    ],
    manyLanguages: false,
  );

  final globalChart = [
    _song(30, 'Pawan Singh', title: 'लॉलीपॉप'), // regional hit on global
    _song(50, 'Bruno Mars', title: 'Die With A Smile'),
    _song(51, 'Lady Gaga', title: 'Disease'),
    _song(52, 'Coldplay', title: 'Feelslikeimfallinginlove'),
    _song(53, 'Kendrick Lamar', title: 'Not Like Us'),
  ];

  group('western-pop listener in India', () {
    test('drops regional uploads, spam, and unverified mixes across every row',
        () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('New releases', [
            _album('reg1', 'Bhojpuri Beats', 'Pawan Singh'),
            _album('reg2', 'नया एल्बम', 'Unknown Local'),
            _album('spam1', 'Hits (slowed + reverb)', 'The Weeknd'),
            _album('wk1', 'Hurry Up Tomorrow', 'The Weeknd'),
            _album('dl1', 'Radical Optimism', 'Dua Lipa'),
            _album('sz1', 'LANA', 'SZA'),
            _album('bm1', 'Romantic', 'Bruno Mars'),
          ], provenance: 'new_release'),
          _shelf('Song mixes', [
            _mix('m1', 'The Weeknd Mix', 'The Weeknd, Dua Lipa and more'),
            _mix('m2', 'SZA Mix', 'SZA, Billie Eilish and more'),
            _mix('m3', 'Bollywood Party Mix', 'Arijit Singh, Pritam and more'),
            _mix('m4', 'Bhojpuri Dance', 'Pawan Singh, Khesari Lal'),
            _mix('m5', 'Workout Energy', 'YouTube Music'), // no evidence
            _mix('m6', 'Karaoke Hits', 'The Weeknd'), // spam
            _mix('m7', 'Dua Lipa Mix', 'Dua Lipa, Sabrina Carpenter and more'),
            _mix('m8', 'Bruno Mars Mix', 'Bruno Mars, Coldplay and more'),
          ]),
          _shelf('Regional hits', [
            _songItem(30, 'Pawan Singh', title: 'लॉलीपॉप'),
            _songItem(31, 'Khesari Lal', title: 'नया दिन'),
            _songItem(32, 'Sid Sriram', title: 'Vennela'),
            _songItem(33, 'Regional Star', title: 'Bangaaru Ravanamma',
                type: MusicQualityFilter.omv),
          ]),
        ],
      ));

      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      // Played artists lead ahead of global releases; regional & spam dropped.
      expect(newRel.items.take(2).map((i) => i.id),
          unorderedEquals(['MPREb_wk1', 'MPREb_dl1']));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_reg1')));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_reg2')));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_spam1')));
      expect(newRel.items.length, greaterThanOrEqualTo(4));

      final mixes = result.sections.singleWhere((s) => s.title == 'Song mixes');
      expect(
        mixes.items.map((i) => i.id),
        containsAll(['VLRD_m1', 'VLRD_m2', 'VLRD_m7', 'VLRD_m8']),
      );
      expect(mixes.items.map((i) => i.id), isNot(contains('VLRD_m3')));
      expect(mixes.items.map((i) => i.id), isNot(contains('VLRD_m4')));
      expect(mixes.items.map((i) => i.id), isNot(contains('VLRD_m5')));
      expect(mixes.items.map((i) => i.id), isNot(contains('VLRD_m6')));

      // Off-taste regional shelf with 0 surviving items is dropped completely.
      expect(result.sections.map((s) => s.title),
          isNot(contains('Regional hits')));
    });

    test('one stray play of a regional artist does not unlock regional rows',
        () {
      final strayHistory = [
        ...westernHistory,
        _song(99, 'Pawan Singh', title: 'One Stray Hit'),
      ];
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: strayHistory,
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('New releases', [
            _album('ps1', 'Pawan New', 'Pawan Singh'),
            _album('wk1', 'Hurry Up Tomorrow', 'The Weeknd'),
            _album('dl1', 'Radical Optimism', 'Dua Lipa'),
            _album('sz1', 'LANA', 'SZA'),
            _album('bm1', 'Romantic', 'Bruno Mars'),
          ], provenance: 'new_release'),
          _shelf('Pawan Singh', [
            _songItem(30, 'Pawan Singh', title: 'लॉलीपॉप'),
            _songItem(31, 'Khesari Lal', title: 'नया दिन'),
            _songItem(32, 'Sid Sriram', title: 'Vennela'),
            _songItem(33, 'Regional Star', title: 'Bangaaru Ravanamma',
                type: MusicQualityFilter.omv),
          ], strapline: 'Similar to'),
        ],
      ));

      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_ps1')));
      // "Similar to Pawan Singh" is NOT exempt from 1 stray play.
      expect(result.sections.map((s) => s.title), isNot(contains('Pawan Singh')));
    });
  });

  group('Hindi listener in India', () {
    test('keeps Hindi music and drops unchosen other-language & spam rows', () {
      final hindiRegional = HomeCharts(
        songs: regionalIndia.songs,
        videos: regionalIndia.videos,
        languages: [hindiChart],
        manyLanguages: true,
      );
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: hindiHistory,
        regional: hindiRegional,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'hi', 'en'},
        shelves: [
          _shelf('New releases', [
            _album('hi1', 'Soulful', 'Arijit Singh'),
            _album('hi2', 'Dunki OST', 'Pritam'),
            _album('hi3', 'Melodies', 'Shreya Ghoshal'),
            _album('hi4', 'Vishal Single', 'Vishal Mishra'),
            _album('bh1', 'Bhojpuri Blast', 'Pawan Singh'),
            _album('te1', 'Telugu Hits', 'Sid Sriram'),
            _album('sp1', 'Arijit (8D Audio)', 'Arijit Singh'),
          ], provenance: 'new_release'),
          _shelf('Song mixes', [
            _mix('hm1', 'Arijit Singh Mix', 'Arijit Singh, Pritam and more'),
            _mix('hm2', 'Hindi Romance', 'Shreya Ghoshal, Vishal Mishra'),
            _mix('hm3', 'Pritam Mix', 'Pritam, Arijit Singh'),
            _mix('hm4', 'Bollywood Chill', 'Vishal Mishra, Shreya Ghoshal'),
            _mix('tm1', 'Telugu Mix', 'Sid Sriram, Regional Star'),
          ]),
        ],
      ));

      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      expect(newRel.items.map((i) => i.id),
          containsAll(['MPREb_hi1', 'MPREb_hi2', 'MPREb_hi3', 'MPREb_hi4']));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_bh1')));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_te1')));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_sp1')));

      final mixes = result.sections.singleWhere((s) => s.title == 'Song mixes');
      expect(mixes.items.map((i) => i.id),
          containsAll(['VLRD_hm1', 'VLRD_hm2', 'VLRD_hm3', 'VLRD_hm4']));
      expect(mixes.items.map((i) => i.id), isNot(contains('VLRD_tm1')));
    });
  });

  group('account-own shelves when signed in vs signed out', () {
    test('signed-in keeps personal shelves and drops only spam', () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        shelves: [
          _shelf('Listen again', [
            _songItem(101, 'Obscure Indie', title: 'Hidden Gem 1'),
            _songItem(102, 'Obscure Indie 2', title: 'Hidden Gem 2'),
            _songItem(103, 'Obscure Indie 3', title: 'Hidden Gem 3'),
            _songItem(104, 'Obscure Indie 4', title: 'Hidden Gem 4'),
            _songItem(105, 'Uploader', title: 'Clip',
                type: MusicQualityFilter.ugc, linked: false),
            _songItem(106, 'Podcast Host', title: 'Ep 1',
                type: MusicQualityFilter.podcast, linked: false),
          ]),
          _shelf('From your library', [
            _album('lib1', 'Saved Album 1', 'Indie Act 1'),
            _album('lib2', 'Saved Album 2', 'Indie Act 2'),
            _album('lib3', 'Saved Album 3', 'Indie Act 3'),
            _album('lib4', 'Saved Album 4', 'Indie Act 4'),
            _album('lib5', 'Karaoke Version', 'Karaoke Band'),
          ]),
          _shelf('The Weeknd', [
            _songItem(110, 'Frank Ocean', title: 'Nights'),
            _songItem(111, 'Brent Faiyaz', title: 'Clouded'),
            _songItem(112, 'Bryson Tiller', title: 'Exchange'),
            _songItem(113, 'PARTYNEXTDOOR', title: 'Recognize'),
            _songItem(114, 'Spammer', title: 'Reaction Video',
                type: MusicQualityFilter.omv, linked: false),
          ], strapline: 'Similar to'),
        ],
      ));

      expect(result.sections.map((s) => s.title),
          containsAllInOrder(['Listen again', 'From your library', 'The Weeknd']));
      final listen =
          result.sections.singleWhere((s) => s.title == 'Listen again');
      expect(listen.items.map((i) => i.id),
          [_vid(101), _vid(102), _vid(103), _vid(104)]);
      final library =
          result.sections.singleWhere((s) => s.title == 'From your library');
      expect(library.items.map((i) => i.id),
          ['MPREb_lib1', 'MPREb_lib2', 'MPREb_lib3', 'MPREb_lib4']);
      final sim = result.sections.singleWhere((s) => s.title == 'The Weeknd');
      expect(sim.items.map((i) => i.id),
          [_vid(110), _vid(111), _vid(112), _vid(113)]);
    });

    test('signed-out does not treat YouTube shelves as personal', () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        shelves: [
          _shelf('Mixed for you', [
            _mix('x1', 'Bhojpuri Mix', 'Pawan Singh, Khesari Lal'),
            _mix('x2', 'Telugu Mix', 'Sid Sriram'),
            _mix('x3', 'Generic Mix', 'YouTube Music'),
            _mix('x4', 'Another Regional', 'Regional Star'),
          ]),
        ],
      ));
      expect(result.sections.map((s) => s.title),
          isNot(contains('Mixed for you')));
    });
  });

  group('signed out with no history (cold guest)', () {
    test('provides sensible current music for phone language/region, never empty',
        () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        global: globalChart,
        regional: HomeCharts(
          songs: regionalIndia.songs,
          languages: [hindiChart],
          manyLanguages: true,
        ),
        newReleases: [
          _song(240, 'Pritam', title: 'Fresh Hindi 1'),
          _song(241, 'Shreya Ghoshal', title: 'Fresh Hindi 2'),
          _song(242, 'Vishal Mishra', title: 'Fresh Hindi 3'),
        ],
        preferredLanguages: const {'hi'},
        shelves: [
          _shelf('New releases', [
            _album('spam', 'Song (slowed + reverb)', 'Someone'),
            _album('hi1', 'Soulful', 'Arijit Singh'),
          ], provenance: 'new_release'),
        ],
      ));

      expect(result.trending, isNotEmpty);
      expect(result.newReleases.length, greaterThanOrEqualTo(4));
      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      expect(newRel.items.length, greaterThanOrEqualTo(4));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_spam')));
    });

    test('signed out cold guest with global chart and releases gets New releases',
        () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        global: globalChart.skip(1).toList(),
        newReleases: [
          _song(250, 'Lady Gaga', title: 'New Pop 1'),
          _song(251, 'Coldplay', title: 'New Pop 2'),
          _song(252, 'Kendrick Lamar', title: 'New Pop 3'),
        ],
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('New releases', [
            _album('g1', 'Global EP', 'Bruno Mars'),
          ], provenance: 'new_release'),
        ],
      ));
      expect(result.trending, hasLength(4));
      expect(result.newReleases.length, greaterThanOrEqualTo(4));
      expect(
          result.sections
              .singleWhere((s) => s.title == 'New releases')
              .items
              .length,
          greaterThanOrEqualTo(4));
    });
  });

  group('US listener and one-language market', () {
    test('US listener keeps US & global music, leads with played artists', () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        regional: outsideUs, // manyLanguages: false
        outside: HomeCharts(
          current: [_song(60, 'Dua Lipa', title: 'Illusion')],
          songs: [_song(61, 'Raye', title: 'Escapism')],
          manyLanguages: false,
        ),
        global: globalChart,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('New releases', [
            _album('us1', 'Fresh Indie', 'Indie US Band'),
            _album('us2', 'Hurry Up Tomorrow', 'The Weeknd'),
            _album('us3', 'Radical Optimism', 'Dua Lipa'),
            _album('us4', 'Short n Sweet', 'Sabrina Carpenter'),
            _album('us5', 'नया एल्बम', 'Unknown Hindi'),
          ], provenance: 'new_release'),
        ],
      ));

      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      // Played artists first.
      expect(newRel.items.take(2).map((i) => i.id),
          unorderedEquals(['MPREb_us2', 'MPREb_us3']));
      // Normal US album stays, foreign script upload drops.
      expect(newRel.items.map((i) => i.id), contains('MPREb_us1'));
      expect(newRel.items.map((i) => i.id), isNot(contains('MPREb_us5')));
    });

    test('one-language market keeps local market music only when listener plays it',
        () {
      final jpChart = HomeCharts(
        songs: [
          _song(70, 'YOASOBI', title: 'アイドル'),
          _song(71, 'Ado', title: '唱'),
          _song(72, 'Kenshi Yonezu', title: 'Kick Back'),
          _song(73, 'Fujii Kaze', title: '死ぬのがいいわ'),
        ],
        manyLanguages: false,
      );
      final jpShelf = _shelf('Recommended albums', [
        _album('jp1', 'THE BOOK 3', 'YOASOBI'),
        _album('jp2', 'Zanmu', 'Ado'),
        _album('jp3', 'LOST CORNER', 'Kenshi Yonezu'),
        _album('jp4', 'LOVE ALL SERVE ALL', 'Fujii Kaze'),
      ]);

      // Listener in Japan who plays Japanese music -> keeps the whole shelf.
      final localListener = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: [_song(74, 'YOASOBI', title: '夜に駆ける'), ...westernHistory.take(2)],
        regional: jpChart,
        global: globalChart,
        preferredLanguages: const {'ja'},
        shelves: [jpShelf],
      ));
      expect(
          localListener.sections
              .singleWhere((s) => s.title == 'Recommended albums')
              .items
              .length,
          4);

      // Western-pop listener in Japan who does NOT play Japanese music -> dropped.
      final expatListener = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        regional: jpChart,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'en'},
        shelves: [jpShelf],
      ));
      expect(expatListener.sections.map((s) => s.title),
          isNot(contains('Recommended albums')));
    });
  });

  group('curated Home rows (Music videos, From your likes, New releases)', () {
    test(
        'synthesizes taste-filtered Music videos, From your likes, and omitted New releases',
        () {
      final likes = [
        _song(501, 'Daft Punk', title: 'Instant Crush'),
        _song(502, 'Tame Impala', title: 'Let It Happen'),
        _song(503, 'Phoenix', title: '1901'),
        _song(504, 'MGMT', title: 'Electric Feel'),
        _song(505, 'Spammer', title: 'Bad (slowed + reverb)'),
      ];
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        likes: likes,
        newReleases: [
          _song(511, 'The Weeknd', title: 'New Release 1'),
          _song(512, 'Dua Lipa', title: 'New Release 2'),
          _song(513, 'SZA', title: 'New Release 3'),
          _song(514, 'Bruno Mars', title: 'New Release 4'),
        ],
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('Listen again', [
            _songItem(1, 'The Weeknd', title: 'Blinding Lights'),
            _songItem(2, 'The Weeknd', title: 'Starboy'),
            _songItem(3, 'Dua Lipa', title: 'Levitating'),
            _songItem(4, 'Dua Lipa', title: 'Houdini'),
          ]),
        ],
      ));

      final titles = result.sections.map((s) => s.title).toList();
      expect(titles, containsAll(['Listen again', 'New releases', 'Music videos', 'From your likes']));

      final videos =
          result.sections.singleWhere((s) => s.title == 'Music videos');
      expect(videos.presentation, HomePresentation.videoRail);
      expect(videos.items.length, greaterThanOrEqualTo(4));
      expect(videos.items.every((i) => i.contentType == HomeContentType.video),
          isTrue);
      // Regional Indian music video is excluded for western-pop listener.
      expect(videos.items.map((i) => i.id), isNot(contains(_vid(33))));

      final fromLikes =
          result.sections.singleWhere((s) => s.title == 'From your likes');
      expect(fromLikes.items.length, 4);
      expect(fromLikes.items.map((i) => i.id), isNot(contains(_vid(505))));

      // Neighbouring rows never repeat an item.
      for (var i = 1; i < result.sections.length; i++) {
        final prev = result.sections[i - 1].items.map((x) => x.id).toSet();
        final curr = result.sections[i].items.map((x) => x.id).toSet();
        expect(prev.intersection(curr), isEmpty);
      }
    });
  });

  group('short rows, refill, neighbour dedupe, loaded mix tracks, stability & snapshots',
      () {
    test('short song row (<4) refills when >=50% survive, drops when <50% survive',
        () {
      final playedRelease1 = _song(201, 'The Weeknd', title: 'New Drop 1');
      final playedRelease2 = _song(202, 'Dua Lipa', title: 'New Drop 2');
      final playedRelease3 = _song(203, 'David Guetta', title: 'New Drop 3');

      final refilled = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        newReleases: [playedRelease1, playedRelease2, playedRelease3],
        regional: regionalIndia,
        outside: outsideUs,
        shelves: [
          _shelf('Recommended songs', [
            _songItem(200, 'The Weeknd', title: 'Keep Song 1'),
            _songItem(204, 'Dua Lipa', title: 'Keep Song 2'),
            _songItem(30, 'Pawan Singh', title: 'लॉलीपॉप'),
          ]),
        ],
      ));
      expect(refilled.sections.first.title, 'Recommended songs');
      final items = refilled.sections.first.items;
      expect(items.length, 4);
      expect(items.take(2).map((i) => i.id), [_vid(200), _vid(204)]);
      // Played artists' new releases filled slots 3..4.
      expect(items.skip(2).every((i) =>
              i.id == playedRelease1.id ||
              i.id == playedRelease2.id ||
              i.id == playedRelease3.id),
          isTrue);

      // Fewer than half of original items surviving (<50%) -> dropped, never refilled.
      final droppedMajority = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        newReleases: [playedRelease1, playedRelease2, playedRelease3],
        regional: regionalIndia,
        outside: outsideUs,
        shelves: [
          _shelf('Mostly regional', [
            _songItem(200, 'The Weeknd', title: 'Keep Song 1'),
            _songItem(30, 'Pawan Singh', title: 'लॉलीपॉप'),
            _songItem(31, 'Khesari Lal', title: 'नया दिन'),
            _songItem(32, 'Sid Sriram', title: 'Vennela'),
          ]),
        ],
      ));
      expect(droppedMajority.sections.map((s) => s.title),
          isNot(contains('Mostly regional')));

      // Without enough played-artist refill items, short row is dropped.
      final dropped = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: [_song(1, 'The Weeknd')],
        regional: regionalIndia,
        shelves: [
          _shelf('Recommended songs', [
            _songItem(200, 'The Weeknd', title: 'Keep Song'),
          ]),
        ],
      ));
      expect(dropped.sections.map((s) => s.title),
          isNot(contains('Recommended songs')));
    });

    test('already-loaded mix tracks judge a creditless mix without network', () {
      final loadedGood = [
        _song(210, 'The Weeknd', title: 'A'),
        _song(211, 'Dua Lipa', title: 'B'),
      ];
      final loadedRegional = [
        _song(30, 'Pawan Singh', title: 'लॉलीपॉप'),
        _song(31, 'Khesari Lal', title: 'नया दिन'),
      ];
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        regional: regionalIndia,
        outside: outsideUs,
        knownCollectionTracks: {
          'RD_good1': loadedGood,
          'RD_good2': loadedGood,
          'RD_good3': loadedGood,
          'RD_good4': loadedGood,
          'RD_bad': loadedRegional,
        },
        shelves: [
          _shelf('Song mixes', [
            _mix('good1', 'Chill Drive', 'YouTube Music'),
            _mix('good2', 'Night Pop', 'YouTube Music'),
            _mix('good3', 'Late Shift', 'YouTube Music'),
            _mix('good4', 'Neon Pulse', 'YouTube Music'),
            _mix('bad', 'Party Night', 'YouTube Music'),
          ]),
        ],
      ));
      final ids = result.sections
          .singleWhere((s) => s.title == 'Song mixes')
          .items
          .map((i) => i.id)
          .toList();
      expect(ids, ['VLRD_good1', 'VLRD_good2', 'VLRD_good3', 'VLRD_good4']);
    });

    test('no item is repeated across neighbouring rows', () {
      final shared = _songItem(1, 'The Weeknd', title: 'Blinding Lights');
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        outside: outsideUs,
        global: globalChart,
        shelves: [
          _shelf('Listen again', [
            shared,
            _songItem(2, 'The Weeknd', title: 'Starboy'),
            _songItem(3, 'Dua Lipa', title: 'Levitating'),
            _songItem(4, 'Dua Lipa', title: 'Houdini'),
          ]),
          _shelf('Recommended songs', [
            shared, // duplicate of preceding row -> must be removed
            _songItem(540, 'SZA', title: 'Kill Bill'),
            _songItem(541, 'Sabrina Carpenter', title: 'Feather'),
            _songItem(542, 'Billie Eilish', title: 'Happier Than Ever'),
            _songItem(543, 'Charli XCX', title: 'Von Dutch'),
          ]),
        ],
      ));
      expect(result.sections.length, greaterThanOrEqualTo(2));
      for (var i = 1; i < result.sections.length; i++) {
        final prev = result.sections[i - 1].items.map((x) => x.id).toSet();
        final curr = result.sections[i].items.map((x) => x.id).toSet();
        expect(prev.intersection(curr), isEmpty);
      }
    });

    test('stable within a day and rotates on a new day', () {
      HomePicks run(int day) => HomePickSources.select(HomePickSources(
            day: day,
            signedIn: false,
            history: westernHistory,
            outside: outsideUs,
            global: globalChart,
            newReleases: [
              for (var i = 300; i < 308; i++) _song(i, 'Artist $i'),
              _song(310, 'The Weeknd', title: 'W1'),
              _song(311, 'Dua Lipa', title: 'D1'),
              _song(312, 'David Guetta', title: 'G1'),
            ],
            shelves: [
              _shelf('New releases', [
                _album('a1', 'One', 'The Weeknd'),
                _album('a2', 'Two', 'Dua Lipa'),
                _album('a3', 'Three', 'David Guetta'),
                _album('a4', 'Four', 'SZA'),
                _album('a5', 'Five', 'Sabrina Carpenter'),
              ], provenance: 'new_release'),
            ],
          ));

      final day1a = run(5);
      final day1b = run(5);
      final day2 = run(6);
      List<String> relIds(HomePicks p) => p.sections
          .singleWhere((s) => s.title == 'New releases')
          .items
          .map((i) => i.id)
          .toList();
      expect(relIds(day1a), relIds(day1b));
      expect(relIds(day1a), isNot(relIds(day2)));
    });

    test('1.3.1 snapshots (schema v7 and legacy HomePicks) are rejected', () {
      final feed = HomeFeed(
        sections: [
          _shelf('New releases', [
            _album('a1', 'One', 'The Weeknd'),
            _album('a2', 'Two', 'Dua Lipa'),
            _album('a3', 'Three', 'SZA'),
            _album('a4', 'Four', 'Bruno Mars'),
          ]),
        ],
        fetchedAt: DateTime(2026),
        source: 'ytm_home',
        filtered: true,
      );
      final v7Json = feed.toJson()..['schema'] = 7;
      expect(HomeFeed.fromJson(v7Json), isNull);

      final restoredFeed = HomeFeed.fromJson(feed.toJson());
      expect(restoredFeed, isNotNull);
      expect(restoredFeed!.filtered, isTrue);

      // Legacy 1.3.1 HomePicks (no version field 'v') decodes empty.
      final legacyPicks = jsonEncode({
        'quick': [_song(1, 'The Weeknd').toJson()],
        'trending': [_song(2, 'Dua Lipa').toJson()],
      });
      final decodedLegacy = HomePicks.decode(legacyPicks);
      expect(decodedLegacy.quick, isEmpty);
      expect(decodedLegacy.trending, isEmpty);
      expect(decodedLegacy.sections, isEmpty);

      // Current HomePicks preserves filtered sections & newReleases.
      final picks = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        outside: outsideUs,
        global: globalChart,
        shelves: feed.sections,
      ));
      final roundtrip = HomePicks.decode(picks.encode());
      expect(roundtrip.sections.map((s) => s.title), contains('New releases'));
      expect(roundtrip.newReleases.length, greaterThanOrEqualTo(4));
    });

    test('an unreadable country never lets unknown local uploads in', () {
      HomeTaste taste(String? country) => HomeTaste(
            signedIn: false,
            familiar: westernHistory,
            likes: const [],
            regional: const HomeCharts(manyLanguages: false),
            outside: outsideUs,
            global: globalChart,
            preferredLanguages: const {'en'},
            preferredCountries: const {'US'},
            connectionCountry: country,
          );
      final shelf = _shelf('New releases', [
        _songItem(901, 'Ijaan Records', title: 'Dil Ke Tukde Tukde'),
        _songItem(902, 'The Weeknd', title: 'New One'),
      ]);
      List<String> kept(String? country) => shelf.items
          .where((i) => taste(country).matchesHomeItem(i))
          .map((i) => i.id)
          .toList();
      expect(kept(null), [_vid(902)]);
      expect(kept('IN'), [_vid(902)]);
      expect(kept('US'), [_vid(901), _vid(902)]);
    });

    test('FallbackHomeSource drops spam and HomeComposer enforces taste', () {
      final fallbackSection = FallbackHomeSource.sectionFromTracks(
        id: 'new_releases',
        title: 'New releases',
        tracks: [
          _song(401, 'The Weeknd', title: 'Clean Single'),
          _song(402, 'Spammer', title: 'Track (slowed + reverb)'),
          _song(403, 'Uploader', title: 'Fan Video',
              type: MusicQualityFilter.ugc, linked: false),
          _song(404, 'Dua Lipa', title: 'Clean Single 2'),
        ],
        presentation: HomePresentation.grid,
        provenance: 'new_release',
      );
      expect(fallbackSection.items.map((i) => i.id), [_vid(401), _vid(404)]);

      final taste = HomeTaste(
        signedIn: false,
        familiar: westernHistory,
        likes: const [],
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'en'},
      );
      final composed = const HomeComposer().compose(
        primary: HomeFeed(
          sections: [
            _shelf('New releases', [
              _album('r1', 'Regional', 'Pawan Singh'),
              _album('w1', 'One', 'The Weeknd'),
              _album('w2', 'Two', 'Dua Lipa'),
              _album('w3', 'Three', 'SZA'),
              _album('w4', 'Four', 'Sabrina Carpenter'),
            ], provenance: 'new_release'),
          ],
          fetchedAt: DateTime(2026),
          source: 'ytm_home',
        ),
        fallback: null,
        taste: taste,
        day: 0,
      );
      expect(composed, isNotNull);
      expect(composed!.filtered, isTrue);
      final newRelSection =
          composed.sections.singleWhere((s) => s.title == 'New releases');
      expect(newRelSection.items.map((i) => i.id),
          isNot(contains('MPREb_r1')));
    });
  });

  group('Home review regressions (items 1, 4, 5, 6, 7)', () {
    test(
        'item 1: signed-in account with no local evidence and failed charts keeps >= 3 clean non-regional shelves',
        () {
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        // No local history, no likes, and charts failed (all empty).
        regional: HomeCharts(
          songs: [
            _song(30, 'Pawan Singh', title: 'लॉलीपॉप'),
            _song(31, 'Khesari Lal', title: 'नया दिन'),
          ],
          manyLanguages: true,
        ),
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('Picked for you', [
            _album('p1', 'Midnight Echoes', 'Indie Act A'),
            _album('p2', 'Golden Hour', 'Indie Act B'),
            _album('p3', 'Neon Skyline', 'Indie Act C'),
            _album('p4', 'Velvet Morning', 'Indie Act D'),
          ]),
          _shelf('Recommended albums', [
            _album('r1', 'Paper Moons', 'Indie Act E'),
            _album('r2', 'Glass Harbor', 'Indie Act F'),
            _album('r3', 'Static Bloom', 'Indie Act G'),
            _album('r4', 'Soft Horizon', 'Indie Act H'),
          ]),
          _shelf('Evening chill', [
            _songItem(601, 'Indie Act I', title: 'Drift'),
            _songItem(602, 'Indie Act J', title: 'Quiet Tide'),
            _songItem(603, 'Indie Act K', title: 'Slow Burn'),
            _songItem(604, 'Indie Act L', title: 'Night Air'),
          ]),
          _shelf('Spam row', [
            _songItem(610, 'Uploader', title: 'Slowed + Reverb',
                type: MusicQualityFilter.ugc, linked: false),
            _songItem(611, 'Uploader 2', title: 'Podcast Ep 1',
                type: MusicQualityFilter.podcast, linked: false),
            _songItem(612, 'Uploader 3', title: 'Karaoke Version',
                type: MusicQualityFilter.ugc, linked: false),
            _songItem(613, 'Uploader 4', title: '8D Audio Mix',
                type: MusicQualityFilter.ugc, linked: false),
          ]),
          _shelf('Regional row', [
            _songItem(30, 'Pawan Singh', title: 'लॉलीपॉप'),
            _songItem(31, 'Khesari Lal', title: 'नया दिन'),
            _songItem(620, 'Local Star', title: 'भोजपुरी गीत'),
            _songItem(621, 'Local Star 2', title: 'भोजपुरी गाना'),
          ]),
        ],
      ));

      expect(result.sections.length, greaterThanOrEqualTo(3));
      expect(result.sections.map((s) => s.title),
          containsAll(['Picked for you', 'Recommended albums', 'Evening chill']));
      expect(result.sections.map((s) => s.title), isNot(contains('Spam row')));
      expect(
          result.sections.map((s) => s.title), isNot(contains('Regional row')));
    });

    test(
        'item 4: old global hits never become New releases and plain songs never refill Song mixes',
        () {
      final oldHits = [
        _song(701, 'Bruno Mars', title: 'Old Global Hit 1'),
        _song(702, 'Lady Gaga', title: 'Old Global Hit 2'),
        _song(703, 'Coldplay', title: 'Old Global Hit 3'),
        _song(704, 'Kendrick Lamar', title: 'Old Global Hit 4'),
      ];
      final playedReleaseSongs = [
        _song(710, 'The Weeknd', title: 'Fresh Song 1'),
        _song(711, 'Dua Lipa', title: 'Fresh Song 2'),
        _song(712, 'David Guetta', title: 'Fresh Song 3'),
      ];

      // Only 1 real release + old global hits -> New releases must NOT be
      // padded with old global hits, and short New releases shelf must drop.
      final resReleases = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        global: oldHits,
        outside: outsideUs,
        shelves: [
          _shelf('New releases', [
            _album('only1', 'Actual Album', 'The Weeknd'),
          ], provenance: 'new_release'),
        ],
      ));
      expect(resReleases.newReleases.map((t) => t.id), ['MPREb_only1']);
      expect(resReleases.sections.map((s) => s.title),
          isNot(contains('New releases')));

      // Short Song mixes shelf must NOT be refilled with plain songs; drop it.
      final resMixesDropped = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        newReleases: playedReleaseSongs,
        regional: regionalIndia,
        outside: outsideUs,
        shelves: [
          _shelf('Song mixes', [
            _mix('keep1', 'The Weeknd Mix', 'The Weeknd and more'),
          ]),
        ],
      ));
      expect(resMixesDropped.sections.map((s) => s.title),
          isNot(contains('Song mixes')));

      // When enough clean playlists/mixes exist, Song mixes refills with mixes
      // only (every item stays a playlist, never a plain song).
      final resMixesRefilled = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: westernHistory,
        newReleases: playedReleaseSongs,
        regional: regionalIndia,
        outside: outsideUs,
        shelves: [
          _shelf('Song mixes', [
            _mix('m1', 'The Weeknd Mix', 'The Weeknd and more'),
            _mix('m2', 'Dua Lipa Mix', 'Dua Lipa and more'),
          ]),
          _shelf('More mixes', [
            _mix('m3', 'David Guetta Mix', 'David Guetta and more'),
            _mix('m4', 'SZA Mix', 'SZA and more'),
            _mix('m5', 'Bruno Mars Mix', 'Bruno Mars and more'),
            _mix('m6', 'Coldplay Mix', 'Coldplay and more'),
          ]),
        ],
      ));
      final songMixes =
          resMixesRefilled.sections.singleWhere((s) => s.title == 'Song mixes');
      expect(songMixes.items.length, 4);
      expect(
          songMixes.items.every((i) => i.contentType == HomeContentType.playlist),
          isTrue);
    });

    test(
        'item 5: playing Future does not admit Future Bass; only credits or explicit title forms match',
        () {
      final history = [
        _song(730, 'Future', title: 'Mask Off'),
        _song(731, 'Future', title: 'Life Is Good'),
        _song(732, 'Drake', title: 'Gods Plan'),
        _song(733, 'Drake', title: 'One Dance'),
        _song(734, 'Taylor Swift', title: 'Style'),
        _song(735, 'Taylor Swift', title: 'Blank Space'),
      ];
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: history,
        regional: regionalIndia,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('Song mixes', [
            _mix('fb', 'Future Bass', 'YouTube Music'),
            _mix('fm_nocred', 'Future Mix', 'YouTube Music'),
            _mix('fm_cred', 'Future Mix', 'Future, Metro Boomin'),
            _mix('dr_sub', 'Drake Passage Ambient', 'YouTube Music'),
            _mix('dr_rad', 'Drake Radio', 'YouTube Music'),
            _mix('ts_this', 'This is Taylor Swift', 'YouTube Music'),
            _mix('ts_best', 'Best of Taylor Swift', 'YouTube Music'),
            _mix('dr_more', 'Drake & more', 'YouTube Music'),
          ]),
        ],
      ));
      final ids = result.sections
          .singleWhere((s) => s.title == 'Song mixes')
          .items
          .map((i) => i.id)
          .toList();
      expect(ids, isNot(contains('VLRD_fb')));
      expect(ids, isNot(contains('VLRD_fm_nocred')));
      expect(ids, isNot(contains('VLRD_dr_sub')));
      expect(
        ids,
        containsAll([
          'VLRD_fm_cred',
          'VLRD_dr_rad',
          'VLRD_ts_this',
          'VLRD_ts_best',
          'VLRD_dr_more',
        ]),
      );
    });

    test(
        'item 6: localised personal shelves (Tus playlists, Volver a escuchar, Similar a) survive via source metadata',
        () async {
      Map<String, dynamic> twoRowPlaylist(String browseId, String title) => {
            'musicTwoRowItemRenderer': {
              'title': {
                'runs': [
                  {'text': title}
                ]
              },
              'subtitle': {
                'runs': [
                  {'text': 'Playlist • User'}
                ]
              },
              'navigationEndpoint': {
                'browseEndpoint': {'browseId': browseId}
              },
              'thumbnailRenderer': {
                'musicThumbnailRenderer': {
                  'thumbnail': {
                    'thumbnails': [
                      {'url': 'https://img/$browseId.jpg'}
                    ]
                  }
                }
              },
            }
          };

      Map<String, dynamic> twoRowSong(String videoId, String title, String artist) => {
            'musicTwoRowItemRenderer': {
              'title': {
                'runs': [
                  {'text': title}
                ]
              },
              'subtitle': {
                'runs': [
                  {
                    'text': artist,
                    'navigationEndpoint': {
                      'browseEndpoint': {'browseId': 'UC_artist_$videoId'}
                    }
                  }
                ]
              },
              'navigationEndpoint': {
                'watchEndpoint': {
                  'videoId': videoId,
                  'watchEndpointMusicSupportedConfigs': {
                    'watchEndpointMusicConfig': {
                      'musicVideoType': MusicQualityFilter.atv,
                    }
                  }
                }
              },
              'thumbnailRenderer': {
                'musicThumbnailRenderer': {
                  'thumbnail': {
                    'thumbnails': [
                      {'url': 'https://img/$videoId.jpg'}
                    ]
                  }
                }
              },
            }
          };

      final rawJson = jsonDecode(jsonEncode({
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
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Volver a escuchar'}
                                  ]
                                },
                                'moreContentButton': {
                                  'buttonRenderer': {
                                    'navigationEndpoint': {
                                      'browseEndpoint': {
                                        'browseId': 'FEmusic_history'
                                      }
                                    }
                                  }
                                }
                              }
                            },
                            'contents': [
                              twoRowSong(_vid(801), 'Gem 1', 'Obscure Act 1'),
                              twoRowSong(_vid(802), 'Gem 2', 'Obscure Act 2'),
                              twoRowSong(_vid(803), 'Gem 3', 'Obscure Act 3'),
                              twoRowSong(_vid(804), 'Gem 4', 'Obscure Act 4'),
                            ],
                          }
                        },
                        {
                          'musicCarouselShelfRenderer': {
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Tus playlists'}
                                  ]
                                },
                                'moreContentButton': {
                                  'buttonRenderer': {
                                    'navigationEndpoint': {
                                      'browseEndpoint': {
                                        'browseId': 'FEmusic_liked_playlists'
                                      }
                                    }
                                  }
                                }
                              }
                            },
                            'contents': [
                              twoRowPlaylist('VLPL_u1', 'Gym Mix'),
                              twoRowPlaylist('VLPL_u2', 'Roadtrip'),
                              twoRowPlaylist('VLPL_u3', 'Sunday Chill'),
                              twoRowPlaylist('VLPL_u4', 'Late Coding'),
                            ],
                          }
                        },
                        {
                          'musicCarouselShelfRenderer': {
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'strapline': {
                                  'runs': [
                                    {'text': 'Similar a'}
                                  ]
                                },
                                'title': {
                                  'runs': [
                                    {
                                      'text': 'The Weeknd',
                                      'navigationEndpoint': {
                                        'browseEndpoint': {
                                          'browseId': 'UC0WP5P-ufpRfjbNrmOWwLBQ'
                                        }
                                      }
                                    }
                                  ]
                                },
                              }
                            },
                            'contents': [
                              twoRowSong(_vid(811), 'Nights', 'Frank Ocean'),
                              twoRowSong(_vid(812), 'Clouded', 'Brent Faiyaz'),
                              twoRowSong(_vid(813), 'Exchange', 'Bryson Tiller'),
                              twoRowSong(
                                  _vid(814), 'Recognize', 'PARTYNEXTDOOR'),
                            ],
                          }
                        },
                      ]
                    }
                  }
                }
              }
            ]
          }
        }
      })) as Map<String, dynamic>;

      final source = YouTubeMusicHomeSource(InnerTubeService.instance);
      final parsed = await source.parseResponse(rawJson);
      expect(parsed, isNotNull);

      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        regional: regionalIndia,
        outside: outsideUs,
        global: globalChart,
        preferredLanguages: const {'es'},
        shelves: parsed!.sections,
      ));

      expect(
        result.sections.map((s) => s.title),
        containsAllInOrder(['Volver a escuchar', 'Tus playlists', 'The Weeknd']),
      );
    });

    test(
        'item 7: Quick picks drops under 4 items and final last row never repeats Trending songs',
        () {
      // Quick picks with only 3 tracks and no refill must not stay with 3.
      final shortQuick = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: [
          _song(901, 'Artist A', title: 'One'),
          _song(902, 'Artist B', title: 'Two'),
          _song(903, 'Artist C', title: 'Three'),
        ],
        shelves: [
          _shelf('Quick picks', [
            _songItem(901, 'Artist A', title: 'One'),
            _songItem(902, 'Artist B', title: 'Two'),
            _songItem(903, 'Artist C', title: 'Three'),
          ]),
        ],
      ));
      expect(
        shortQuick.sections.where((s) => s.title == 'Quick picks'),
        isEmpty,
      );

      // Last row before Trending repeats a Trending song and has only 4 items:
      // must never leave the overlap in the final last row (even for personal).
      final trendingOverlap = [
        _song(950, 'Bruno Mars', title: 'Die With A Smile'),
        _song(951, 'Lady Gaga', title: 'Disease'),
        _song(952, 'Coldplay', title: 'Feelslikeimfallinginlove'),
        _song(953, 'Kendrick Lamar', title: 'Not Like Us'),
        _song(954, 'Billie Eilish', title: 'Birds of a Feather'),
      ];
      final resOverlap = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: true,
        history: westernHistory,
        global: trendingOverlap,
        outside: outsideUs,
        shelves: [
          _shelf('Listen again', [
            _songItem(1, 'The Weeknd', title: 'Blinding Lights'),
            _songItem(2, 'The Weeknd', title: 'Starboy'),
            _songItem(3, 'Dua Lipa', title: 'Levitating'),
            _songItem(950, 'Bruno Mars', title: 'Die With A Smile'),
          ]),
        ],
      ));
      final visibleTrendingIds =
          resOverlap.trending.take(5).map((t) => t.id).toSet();
      if (resOverlap.sections.isNotEmpty) {
        final lastRowIds =
            resOverlap.sections.last.items.map((i) => i.id).toSet();
        expect(lastRowIds.intersection(visibleTrendingIds), isEmpty);
        expect(resOverlap.sections.last.items.length, greaterThanOrEqualTo(4));
      }
    });

    test(
        'item B: chart songs (Training Season, Merry Christmas) never refill New releases, and no Christmas songs outside December in any refilled row',
        () {
      final aprilDay = DateTime.utc(2026, 4, 15).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay;
      final decDay = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay;

      final history = [
        _song(960, 'Dua Lipa', title: 'Levitating'),
        _song(961, 'Dua Lipa', title: 'Houdini'),
        _song(962, 'Ed Sheeran', title: 'Shivers'),
        _song(963, 'Ed Sheeran', title: 'Bad Habits'),
      ];
      final oldChartHits = [
        _song(970, 'Dua Lipa', title: 'Training Season'),
        _song(971, 'Ed Sheeran & Elton John', title: 'Merry Christmas'),
        _song(972, 'Wham!', title: 'Last Christmas'),
        _song(973, 'Mariah Carey', title: 'All I Want for Christmas Is You'),
      ];

      // 1) Too few real releases -> New releases row is dropped; Training Season
      // and Merry Christmas from charts never enter New releases.
      final noNewRel = HomePickSources.select(HomePickSources(
        day: aprilDay,
        signedIn: false,
        history: history,
        global: oldChartHits,
        outside: HomeCharts(songs: oldChartHits, manyLanguages: false),
        shelves: [
          _shelf('New releases', [
            _album('real1', 'Fresh EP', 'Dua Lipa'),
          ], provenance: 'new_release'),
        ],
      ));
      expect(noNewRel.sections.map((s) => s.title),
          isNot(contains('New releases')));
      expect(noNewRel.newReleases.map((t) => t.trackName),
          isNot(contains('Training Season')));
      expect(noNewRel.newReleases.map((t) => t.trackName),
          isNot(contains('Merry Christmas')));

      // 2) Short song row refilled in April: Christmas songs by played artists
      // must NOT be used to refill outside December.
      final xmasPool = [
        _song(980, 'Ed Sheeran & Elton John', title: 'Merry Christmas'),
        _song(981, 'Ed Sheeran', title: 'Jingle Bell Rock'),
        _song(982, 'Dua Lipa', title: 'Fresh Spring Single'),
        _song(983, 'Ed Sheeran', title: 'Autumn Leaves'),
        _song(984, 'Dua Lipa', title: 'Midnight Dance'),
      ];
      final aprilRefill = HomePickSources.select(HomePickSources(
        day: aprilDay,
        signedIn: false,
        history: history,
        newReleases: xmasPool,
        shelves: [
          _shelf('Recommended songs', [
            _songItem(985, 'Dua Lipa', title: 'Keep One'),
          ]),
        ],
      ));
      final aprilRow = aprilRefill.sections
          .singleWhere((s) => s.title == 'Recommended songs');
      expect(aprilRow.items, hasLength(4));
      expect(aprilRow.items.map((i) => i.title),
          isNot(contains('Merry Christmas')));
      expect(aprilRow.items.map((i) => i.title),
          isNot(contains('Jingle Bell Rock')));

      // 3) In December, Christmas songs ARE allowed to refill.
      final decOnlyPool = [
        _song(990, 'Ed Sheeran & Elton John', title: 'Merry Christmas'),
        _song(991, 'Ed Sheeran', title: 'Jingle Bell Rock'),
        _song(992, 'Dua Lipa', title: 'Silent Night'),
      ];
      final aprilDrops = HomePickSources.select(HomePickSources(
        day: aprilDay,
        signedIn: false,
        history: [
          _song(960, 'Dua Lipa', title: 'Levitating'),
        ],
        newReleases: decOnlyPool,
        shelves: [
          _shelf('Recommended songs', [
            _songItem(960, 'Dua Lipa', title: 'Levitating'),
          ]),
        ],
      ));
      expect(aprilDrops.sections.map((s) => s.title),
          isNot(contains('Recommended songs')));

      final decAllows = HomePickSources.select(HomePickSources(
        day: decDay,
        signedIn: false,
        history: [
          _song(960, 'Dua Lipa', title: 'Levitating'),
          _song(962, 'Ed Sheeran', title: 'Shivers'),
        ],
        newReleases: decOnlyPool,
        shelves: [
          _shelf('Recommended songs', [
            _songItem(960, 'Dua Lipa', title: 'Levitating'),
          ]),
        ],
      ));
      final decRow = decAllows.sections
          .singleWhere((s) => s.title == 'Recommended songs');
      expect(decRow.items, hasLength(4));
      expect(decRow.items.map((i) => i.title), contains('Merry Christmas'));
    });

    test(
        'item C: en-US phone in India with 1 stray play of Tu Mil Jaaye drops India/Bollywood shelves, Cosy season refill, and dedupes Tu Mil Jaaye variants',
        () async {
      // Exact device history: western-pop artists + ONE stray play of Tu Mil Jaaye.
      final deviceHistory = [
        _song(1001, 'The Weeknd', title: 'Blinding Lights'),
        _song(1002, 'The Weeknd', title: 'São Paulo'),
        _song(1003, 'David Guetta', title: 'Titanium'),
        _song(1004, 'David Guetta', title: 'Play Hard'),
        _song(1005, 'Eminem', title: 'Lose Yourself'),
        _song(1006, 'Eminem', title: 'Mockingbird'),
        _song(1007, 'Portugal. The Man', title: 'Feel It Still'),
        _song(1008, 'Dua Lipa', title: 'One Kiss'),
        _song(1009, 'Dua Lipa', title: 'Levitating'),
        _song(
          1010,
          'Sachin-Jigar, Arijit Singh, Ed Sheeran, Madhubanti Bagchi',
          title: 'Tu Mil Jaaye',
        ),
      ];

      // Even with US chart as regional (before India chart arrives!), the
      // Home response itself reveals connection country IN (via responseContext
      // or India's shelf) and Rules 1-3 block all India/Bollywood leakage.
      final result = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: deviceHistory,
        regional: outsideUs, // en-US phone initially got US chart, NOT India's
        outside: outsideUs,
        global: [
          ...globalChart.skip(1),
          _song(1050, 'Ed Sheeran', title: 'Shape of You'),
        ],
        preferredLanguages: const {'en'},
        shelves: [
          _shelf("India's biggest hits", [
            _mix('bh1', 'Bollywood Hitlist',
                'Arijit Singh, Sachin-Jigar, Pritam'),
            _mix('bh2', 'Bollywood Romance Hitlist',
                'Arijit Singh, Shreya Ghoshal, Madhubanti Bagchi'),
            _songItem(1020, 'KING', title: 'Daddy Cool - KING Version'),
            _songItem(
              1010,
              'Sachin-Jigar, Arijit Singh, Ed Sheeran, Madhubanti Bagchi',
              title: 'Tu Mil Jaaye',
            ),
          ]),
          _shelf('Cosy season', [
            _mix('cs1', 'Uncut Bollywood', 'Arijit Singh, Pritam, Vishal'),
            _mix('cs2', 'Bollywood Romantic Moments',
                'Arijit Singh, Shreya Ghoshal'),
            _mix('cs3', 'Desi Rainy Evenings', 'Sachin-Jigar, Jubin Nautiyal'),
            _songItem(1008, 'Dua Lipa', title: 'One Kiss'),
          ]),
          _shelf('New releases', [
            _songItem(1020, 'KING', title: 'Daddy Cool - KING Version'),
            _songItem(
              1010,
              'Sachin-Jigar, Arijit Singh, Ed Sheeran, Madhubanti Bagchi',
              title: 'Tu Mil Jaaye',
            ),
            _album(
              'tmj_king',
              'Tu Mil Jaaye (From "KING")',
              'Arijit Singh, Sachin-Jigar, Ed Sheeran, Madhubanti Bagchi',
              artists: const [
                'Arijit Singh',
                'Sachin-Jigar',
                'Ed Sheeran',
                'Madhubanti Bagchi',
              ],
            ),
            _album('nr1', 'Hurry Up Tomorrow', 'The Weeknd'),
            _album('nr2', 'Radical Optimism', 'Dua Lipa'),
            _album('nr3', 'The Death of Slim Shady', 'Eminem'),
            _album('nr4', 'Forever', 'David Guetta'),
          ], provenance: 'new_release'),
        ],
      ));

      expect(result.sections.map((s) => s.title),
          isNot(contains("India's biggest hits")));
      expect(
          result.sections.map((s) => s.title), isNot(contains('Cosy season')));

      final newRel =
          result.sections.singleWhere((s) => s.title == 'New releases');
      expect(newRel.items.map((i) => i.title),
          isNot(contains('Daddy Cool - KING Version')));
      expect(
          newRel.items.map((i) => i.title), isNot(contains('Tu Mil Jaaye')));
      expect(newRel.items.map((i) => i.title),
          isNot(contains('Tu Mil Jaaye (From "KING")')));
      expect(newRel.items.map((i) => i.id),
          containsAll(['MPREb_nr1', 'MPREb_nr2', 'MPREb_nr3', 'MPREb_nr4']));

      // Playlist with <50% credited artists chosen/trusted is rejected even
      // without a regional title (1 of 4 artists is The Weeknd, 3 unknown).
      final majorityCheck = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: deviceHistory,
        regional: regionalIndia,
        outside: outsideUs,
        preferredLanguages: const {'en'},
        shelves: [
          _shelf('Song mixes', [
            _mix('low_ratio', 'Mixed Bag',
                'The Weeknd, Unknown A, Unknown B, Unknown C'),
            _mix('ok1', 'Pop Hits', 'The Weeknd, Dua Lipa, Unknown A'),
            _mix('ok2', 'Dance Mix', 'David Guetta, Dua Lipa'),
            _mix('ok3', 'Rap & Pop', 'Eminem, The Weeknd'),
            _mix('ok4', 'Indie Pop', 'Portugal. The Man, Dua Lipa'),
          ]),
        ],
      ));
      final mixIds = majorityCheck.sections
          .singleWhere((s) => s.title == 'Song mixes')
          .items
          .map((i) => i.id)
          .toList();
      expect(mixIds, isNot(contains('VLRD_low_ratio')));
      expect(mixIds,
          containsAll(['VLRD_ok1', 'VLRD_ok2', 'VLRD_ok3', 'VLRD_ok4']));

      // Duplicate song under two titles ("Tu Mil Jaaye" song vs
      // "Tu Mil Jaaye (From \"KING\")" single with reordered/hyphenated artists)
      // appears only ONCE even for a Hindi listener who wants it!
      final hindiDupCheck = HomePickSources.select(HomePickSources(
        day: 0,
        signedIn: false,
        history: hindiHistory,
        regional: HomeCharts(
          songs: regionalIndia.songs,
          languages: [hindiChart],
          manyLanguages: true,
        ),
        preferredLanguages: const {'hi', 'en'},
        shelves: [
          _shelf('New releases', [
            _songItem(
              1010,
              'Sachin-Jigar, Arijit Singh, Ed Sheeran, Madhubanti Bagchi',
              title: 'Tu Mil Jaaye',
            ),
            _album(
              'tmj_king',
              'Tu Mil Jaaye (From "KING")',
              'Arijit Singh, Sachin-Jigar, Ed Sheeran, Madhubanti Bagchi',
              artists: const [
                'Arijit Singh',
                'Sachin-Jigar',
                'Ed Sheeran',
                'Madhubanti Bagchi',
              ],
            ),
            _album('hi_a', 'Soulful', 'Arijit Singh'),
            _album('hi_b', 'Dunki OST', 'Pritam'),
            _album('hi_c', 'Melodies', 'Shreya Ghoshal'),
          ], provenance: 'new_release'),
          _shelf("India's biggest hits", [
            _mix('bh1', 'Bollywood Hitlist', 'Arijit Singh, Pritam'),
            _mix('bh2', 'Bollywood Romance Hitlist',
                'Arijit Singh, Shreya Ghoshal'),
            _mix('bh3', 'Hindi Chill', 'Pritam, Vishal Mishra'),
            _mix('bh4', 'Bollywood Acoustic', 'Shreya Ghoshal, Arijit Singh'),
          ]),
        ],
      ));
      // Hindi listener KEEPS India's biggest hits and Bollywood Hitlist!
      expect(hindiDupCheck.sections.map((s) => s.title),
          contains("India's biggest hits"));
      final hindiNewRel =
          hindiDupCheck.sections.singleWhere((s) => s.title == 'New releases');
      final tmjMatches = hindiNewRel.items
          .where((i) => i.title.toLowerCase().contains('tu mil jaaye'))
          .toList();
      expect(tmjMatches, hasLength(1),
          reason:
              'Tu Mil Jaaye and Tu Mil Jaaye (From "KING") must collapse to one');

      // Connection country is extracted passively from FEmusic_home response
      // without any extra network request.
      final rawHomeIn = jsonDecode(jsonEncode({
        'responseContext': {
          'serviceTrackingParams': [
            {
              'service': 'GFEEDBACK',
              'params': [
                {'key': 'gl', 'value': 'IN'},
              ],
            },
          ],
        },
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
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'New releases'}
                                  ]
                                }
                              }
                            },
                            'contents': [
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'Song 1'}
                                    ]
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'The Weeknd'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'watchEndpoint': {'videoId': 'aaaaaaaaaa1'}
                                  },
                                  'thumbnailRenderer': {
                                    'musicThumbnailRenderer': {
                                      'thumbnail': {
                                        'thumbnails': [
                                          {'url': 'https://img/1.jpg'}
                                        ]
                                      }
                                    }
                                  },
                                }
                              },
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'Song 2'}
                                    ]
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'Dua Lipa'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'watchEndpoint': {'videoId': 'aaaaaaaaaa2'}
                                  },
                                  'thumbnailRenderer': {
                                    'musicThumbnailRenderer': {
                                      'thumbnail': {
                                        'thumbnails': [
                                          {'url': 'https://img/2.jpg'}
                                        ]
                                      }
                                    }
                                  },
                                }
                              },
                            ],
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
      })) as Map<String, dynamic>;
      final parsedHome =
          await YouTubeMusicHomeSource(InnerTubeService.instance)
              .parseResponse(rawHomeIn);
      expect(parsedHome, isNotNull);
      expect(InnerTubeService.countryFromResponse(rawHomeIn), 'IN');
    });
  });
}
