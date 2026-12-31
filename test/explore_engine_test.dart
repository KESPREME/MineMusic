import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_policy.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/services/recommendation/ranker.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';

import 'support/no_chance.dart';

Track _t(String id,
    {String? artist, String? album, String? genre, String? type, String? name}) {
  final valid = RegExp(r'^[a-z0-9]{11}$').hasMatch(id);
  return Track(
    id: id,
    trackName: name ?? (valid ? 'Song $id' : (id.isEmpty ? '' : 'Song $id')),
    artistName: artist ?? 'Artist $id',
    albumName: album ?? 'Album $id',
    previewUrl: '',
    source: 'youtube',
    albumArt: 'https://img/$id.jpg',
    durationMs: 180000,
    genre: genre,
    videoType: type,
  );
}

/// An engine whose draw is settled, so an expectation can name an order.
ExploreEngine _inOrder() => ExploreEngine(random: NoChance());

ExploreEngine _seeded(int seed) => ExploreEngine(random: Random(seed));

/// [count] songs, each by an artist of its own, ids `<prefix>000...`.
List<Track> _many(String prefix, int count) => [
      for (var i = 0; i < count; i++)
        _t('$prefix$i'.padRight(11, 'x'), artist: '$prefix artist $i'),
    ];

/// What a listener with history gets: radios, the account's mixes, charts.
ExploreSources _pools() => ExploreSources(
      radios: [
        ExploreRadio(seedId: 'seedone1111', name: 'One', tracks: _many('ra', 30)),
        ExploreRadio(seedId: 'seedtwo2222', name: 'Two', tracks: _many('rb', 30)),
      ],
      account: _many('ac', 30),
      regionalChart: _many('ch', 30),
      newReleases: _many('nr', 10),
      favorites: _many('fv', 20),
    );

TrackEvent _event(String id, String artist,
        {double completion = 0.9, int plays = 4}) =>
    TrackEvent(
      trackId: id,
      artistName: artist,
      completionRate: completion,
      playCount: plays,
      replayCount: 1,
      lastPlayed: DateTime.now(),
    );

void main() {
  group('ExploreEngine pool validation', () {
    test('filters invalid ids and dedupes first-wins across pools', () {
      final engine = _inOrder();
      final bad = _t('MPREb1234567');
      final short = _t('abc');
      final shared = _t('sharedtrack', artist: 'Shared');
      final unique = _t('uniquetrack', artist: 'Unique');
      final items = engine.generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
          account: [bad, shared],
          quickPicks: [shared, short],
          regionalChart: [unique],
        ),
        limit: 10,
        generation: 0,
      );
      final ids = items.map((i) => i.track.id).toSet();
      expect(ids, containsAll(['sharedtrack', 'uniquetrack']));
      expect(items.any((i) => i.track.id == bad.id), isFalse);
      expect(items.any((i) => i.track.id == short.id), isFalse);
      // shared appears once, from the higher-priority pool.
      expect(items.where((i) => i.track.id == 'sharedtrack').length, 1);
      expect(items.firstWhere((i) => i.track.id == 'sharedtrack').source,
          'account');
    });

    test('exclude set removes already-shown ids', () {
      final engine = _inOrder();
      final a = _t('aaa11111111');
      final b = _t('bbb11111111');
      final items = engine.generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
            regionalChart: [a, b], curated: [a]),
        exclude: {'aaa11111111'},
        limit: 10,
        generation: 0,
      );
      expect(items.map((i) => i.track.id), ['bbb11111111']);
    });

    test('filters out incompatible foreign scripts when user profile has no history', () {
      final engine = _inOrder();
      final englishTrack = _t('eng11111111', artist: 'Dua Lipa');
      final hindiTrack = Track(
        id: 'hin11111111',
        trackName: 'Chikni Chameli',
        artistName: 'Shreya Ghoshal',
        albumName: '',
        previewUrl: '',
        source: 'youtube',
        albumArt: 'https://img/cover.jpg',
      );
      final cyrillicTrack = Track(
        id: 'cyr11111111',
        trackName: 'Инстасамка',
        artistName: 'INSTASAMKA',
        albumName: '',
        previewUrl: '',
        source: 'youtube',
        albumArt: 'https://img/cover.jpg',
      );
      final thaiTrack = Track(
        id: 'tha11111111',
        trackName: 'เพลงรัก',
        artistName: 'ศิลปินไทย',
        albumName: '',
        previewUrl: '',
        source: 'youtube',
        albumArt: 'https://img/cover.jpg',
      );
      final hangulTrack = Track(
        id: 'kor11111111',
        trackName: '르세라핌',
        artistName: 'LE SSERAFIM',
        albumName: '',
        previewUrl: '',
        source: 'youtube',
        albumArt: 'https://img/cover.jpg',
      );

      final items = engine.generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
          regionalChart: [englishTrack, hindiTrack, cyrillicTrack, thaiTrack, hangulTrack],
        ),
        limit: 10,
        generation: 0,
      );

      final ids = items.map((i) => i.track.id).toList();
      expect(ids, containsAll(['eng11111111', 'hin11111111', 'kor11111111']));
      expect(ids, isNot(contains('cyr11111111')));
      expect(ids, isNot(contains('tha11111111')));
    });

    test('preserves foreign scripts when user has explicit profile affinity with that script', () {
      final engine = _inOrder();
      final cyrillicTrack = Track(
        id: 'cyr11111111',
        trackName: 'Песня года',
        artistName: 'Виктор Цой',
        albumName: '',
        previewUrl: '',
        source: 'youtube',
        albumArt: 'https://img/cover.jpg',
      );
      final profile = TasteProfile.build(
        events: [
          TrackEvent(
            trackId: 'old11111111',
            artistName: 'Виктор Цой',
            completionRate: 1.0,
            playCount: 5,
            lastPlayed: DateTime.now(),
          ),
        ],
      );

      final items = engine.generate(
        profile: profile,
        sources: ExploreSources(
          regionalChart: [cyrillicTrack],
        ),
        limit: 10,
        generation: 0,
      );

      expect(items.map((i) => i.track.id), contains('cyr11111111'));
    });
  });

  group('ExploreEngine ranking behavior', () {
    test('cold profile: chart popularity dominates unproven pools', () {
      final engine = _inOrder();
      final chartTop = _t('charttop111', artist: 'Chart A');
      final qpUnknown = _t('qpunknown11', artist: 'Unknown B');
      final items = engine.generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
            quickPicks: [qpUnknown], regionalChart: [chartTop]),
        limit: 2,
        generation: 0,
      );
      expect(items.first.track.id, 'charttop111');
      expect(items.first.reason, CandidateReason.regionalTrending);
      // Chart rank propagates as popularity + editorial evidence.
      expect(items.first.score, greaterThan(items.last.score));
    });

    test('a radio seed is never a pick, and the pick names its radio', () {
      final seed = _t('seedtrack11', artist: 'Seed Artist');
      final items = _inOrder().generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
          radios: [
            ExploreRadio(
                seedId: seed.id,
                name: 'Blinding Lights',
                tracks: [seed, _t('othertrack1')]),
          ],
          favorites: [seed],
        ),
        limit: 5,
        generation: 0,
      );
      expect(items.map((i) => i.id), ['othertrack1']);
      expect(items.single.reason, CandidateReason.relatedToListening);
      expect(items.single.reasonText, 'Because you played Blinding Lights');
    });

    test('a radio is named by what the listener did with its seed', () {
      String said(RadioSeed kind, String name) => ExplorePolicy.reasonLabel(
          CandidateReason.relatedToListening,
          radioName: name,
          radioSeed: kind);
      expect(said(RadioSeed.played, 'Tides'), 'Because you played Tides');
      expect(said(RadioSeed.liked, 'Tides'), 'Because you like Tides');
      expect(said(RadioSeed.artist, 'Ann'), 'More like Ann');
      final items = _inOrder().generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(radios: [
          ExploreRadio(
              seedId: 'seedtrack11',
              name: 'Ann',
              kind: RadioSeed.artist,
              tracks: [_t('othertrack1')]),
        ]),
        limit: 5,
        generation: 0,
      );
      expect(items.single.reasonText, 'More like Ann');
    });

    test('warm profile leans to the artist it knows', () {
      final events = List.generate(
          12, (i) => _event('ev0000000$i', 'Beloved Artist'));
      final profile = TasteProfile.build(
          events: events, favoriteArtists: const ['Beloved Artist']);
      final beloved = _t('beloved0001', artist: 'Beloved Artist');
      var first = 0;
      for (var seed = 0; seed < 60; seed++) {
        final items = _seeded(seed).generate(
          profile: profile,
          sources: ExploreSources(account: [..._many('st', 3), beloved]),
          limit: 4,
          generation: 0,
        );
        if (items.first.id == beloved.id) first++;
      }
      // One of four would lead one draw in four if taste counted for nothing.
      expect(first, greaterThan(25));
    });

    test('curated playlists are not called trending', () {
      final items = _inOrder().generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(
            curated: [_t('curated1111')], account: [_t('account1111')]),
        limit: 5,
        generation: 0,
      );
      final reasons = {for (final i in items) i.id: i.reasonText};
      expect(reasons['curated1111'], 'From a curated playlist');
      expect(reasons['account1111'], 'Recommended');
    });

    test('a chart pick is popular by its place in the chart', () {
      final items = _inOrder().generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(regionalChart: _many('ch', 10)),
        limit: 10,
        generation: 0,
      );
      final score = {for (final i in items) i.id: i.score};
      expect(score['ch0xxxxxxxx']!, greaterThan(score['ch9xxxxxxxx']!));
    });

    test('a random upload is left out and the release audio kept', () {
      final items = _inOrder().generate(
        profile: TasteProfile.build(events: const []),
        sources: ExploreSources(account: [
          _t('video111111',
              artist: 'Ann',
              name: 'Tides (Official Video)',
              type: 'MUSIC_VIDEO_TYPE_OMV'),
          _t('audio111111',
              artist: 'Ann', name: 'Tides', type: 'MUSIC_VIDEO_TYPE_ATV'),
          _t('upload11111', type: 'MUSIC_VIDEO_TYPE_UGC'),
        ]),
        limit: 5,
        generation: 0,
      );
      expect(items.map((i) => i.id), ['audio111111']);
    });
  });

  group('ExploreEngine freshness', () {
    final profile = TasteProfile.build(events: const []);

    List<String> ids(ExploreEngine engine, ExploreSources sources,
            {Map<String, int> recent = const {}, int limit = 12}) =>
        [
          for (final i in engine.generate(
              profile: profile,
              sources: sources,
              recent: recent,
              limit: limit,
              generation: 0))
            i.id
        ];

    test('the same seed draws the same batch', () {
      expect(ids(_seeded(7), _pools()), ids(_seeded(7), _pools()));
    });

    test('two sessions differ by a clear majority', () {
      for (var seed = 0; seed < 20; seed++) {
        final one = ids(_seeded(seed), _pools()).toSet();
        final two = ids(_seeded(seed + 100), _pools()).toSet();
        expect(one, hasLength(12));
        expect(one.intersection(two).length, lessThanOrEqualTo(5),
            reason: 'seed $seed');
      }
    });

    test('at most one in six is already known, and never first', () {
      for (var seed = 0; seed < 40; seed++) {
        final batch = ids(_seeded(seed), _pools());
        expect(batch.where((id) => id.startsWith('fv')).length, 2,
            reason: 'seed $seed');
        expect(batch.take(2).where((id) => id.startsWith('fv')), isEmpty);
      }
    });

    test('a liked song in a radio is known too', () {
      final liked = _many('lk', 12);
      final batch = ids(
          _seeded(1),
          ExploreSources(
            radios: [
              ExploreRadio(
                  seedId: 'seedone1111',
                  name: 'One',
                  tracks: [...liked, ..._many('ra', 20)]),
            ],
            favorites: liked,
          ));
      expect(batch.where((id) => id.startsWith('lk')).length, 2);
    });

    test('no source takes over the batch', () {
      for (var seed = 0; seed < 20; seed++) {
        final batch = ids(_seeded(seed), _pools());
        for (final prefix in ['ra', 'rb', 'ac']) {
          final n = batch.where((id) => id.startsWith(prefix)).length;
          expect(n, inInclusiveRange(1, 6), reason: '$prefix, seed $seed');
        }
      }
    });

    test('an artist has two places a batch while there are others', () {
      final songs = [
        for (var i = 0; i < 10; i++)
          _t('same$i'.padRight(11, 'x'), artist: 'Same'),
        ..._many('ot', 10),
      ];
      final batch = ids(_seeded(3), ExploreSources(account: songs));
      expect(batch.where((id) => id.startsWith('same')).length, 2);
    });

    test('songs shown lately stay away', () {
      final sources = ExploreSources(account: _many('ac', 30));
      final first = ids(_seeded(1), sources);
      final next = ids(_seeded(1), sources,
          recent: {for (final id in first) id: 0});
      expect(next, hasLength(12));
      expect(next.toSet().intersection(first.toSet()), isEmpty);
    });

    test('a dry pool gives back what was shown longest ago first', () {
      final songs = _many('ac', 14);
      final recent = {
        for (var i = 0; i < 4; i++) songs[i].id: 0,
        for (var i = 4; i < 8; i++) songs[i].id: 3,
      };
      final batch = ids(_seeded(1), ExploreSources(account: songs),
          recent: recent, limit: 10);
      // The six never shown, then the four of three days ago.
      expect(batch.toSet(), songs.skip(4).map((t) => t.id).toSet());
      expect(batch.skip(6).toSet(),
          songs.sublist(4, 8).map((t) => t.id).toSet());
    });

    test('everything shown still fills the feed', () {
      final songs = _many('ac', 8);
      expect(
          ids(_seeded(1), ExploreSources(account: songs),
              recent: {for (final t in songs) t.id: 0}),
          hasLength(8));
    });

    test('only known songs, offline: they are served', () {
      expect(ids(_seeded(1), ExploreSources(favorites: _many('fv', 8))),
          hasLength(8));
    });
  });

  group('ExploreEngine taste first', () {
    // A listener of two English-language acts, in a region whose chart is not.
    final liked = [
      _t('likedone111', artist: 'Lana Del Rey'),
      _t('likedtwo222', artist: 'Taylor Swift'),
    ];
    final viral = [
      for (var i = 0; i < 20; i++)
        _t('viral$i'.padRight(11, 'x'),
            artist: 'Regional $i', name: 'ढोढ़ी पे दिया $i'),
    ];
    ExploreSources pools() => ExploreSources(
          radios: [
            ExploreRadio(
                seedId: 'likedone111', name: 'One', tracks: _many('ra', 20)),
          ],
          account: _many('ac', 10),
          favorites: liked,
          quickPicks: _many('qp', 10),
          regionalChart: [...viral, ..._many('ch', 20)],
          newReleases: _many('nr', 20),
        );
    bool outside(ExploreItem i) =>
        i.source == 'chart_regional' || i.source == 'new_release';
    List<ExploreItem> draw(int seed, ExploreSources sources,
            {int limit = 14, TasteProfile? profile}) =>
        _seeded(seed).generate(
          profile: profile ?? TasteProfile.build(events: const []),
          sources: sources,
          limit: limit,
          generation: 0,
        );

    test('the first three are radios or the account, charts one in eight', () {
      for (var seed = 0; seed < 100; seed++) {
        for (final limit in [12, 14]) {
          final items = draw(seed, pools(), limit: limit);
          expect(items, hasLength(limit));
          for (final i in items.take(3)) {
            expect(i.source, anyOf('radio', 'account'), reason: 'seed $seed');
          }
          expect(items.where(outside).length, lessThanOrEqualTo(limit ~/ 8),
              reason: 'seed $seed');
        }
      }
    });

    test('a chart song by an artist they play is not counted against it', () {
      final theirs = [
        _t('chartlana11', artist: 'Lana Del Rey'),
        _t('chartswift2', artist: 'Taylor Swift'),
      ];
      final items = draw(
          1,
          ExploreSources(
              favorites: liked,
              account: _many('ac', 4),
              regionalChart: [...theirs, ..._many('ch', 20)]),
          limit: 8);
      expect(items.map((i) => i.id),
          containsAll(['chartlana11', 'chartswift2']));
      expect(items.take(3).where(outside), isEmpty);
    });

    test('a script they play is theirs, chart or not', () {
      final hindi = [_t('hindiliked1', artist: 'अलका', name: 'कितना प्यारा')];
      final items = draw(
          1, ExploreSources(favorites: hindi, regionalChart: viral),
          limit: 10);
      expect(items.where(outside).length, greaterThan(5));
    });

    test('an account alone is taste enough', () {
      final items = draw(
          1,
          ExploreSources(
              signedIn: true,
              quickPicks: _many('qp', 20),
              regionalChart: _many('ch', 20)));
      expect(items.where(outside).length, lessThanOrEqualTo(1));
    });

    test('with no signal at all, charts lead', () {
      var charted = 0;
      for (var seed = 0; seed < 20; seed++) {
        final items = draw(
            seed,
            ExploreSources(
                regionalChart: _many('ch', 20), curated: _many('cu', 20)));
        if (items.first.source == 'chart_regional') charted++;
        expect(items.where(outside).length, greaterThan(5));
      }
      expect(charted, greaterThan(8));
    });

    test('with nothing else to give, the charts keep the feed going', () {
      final items = draw(
          1,
          ExploreSources(
              favorites: liked, regionalChart: _many('ch', 20)),
          limit: 12);
      expect(items.length, greaterThanOrEqualTo(6));
    });

    test('a release by a stranger has little weight', () {
      var strangers = 0;
      var heard = 0;
      final profile = TasteProfile.build(
          events: const [], favoriteArtists: const ['nr artist 0']);
      for (var seed = 0; seed < 100; seed++) {
        final sources = ExploreSources(
            regionalChart: _many('ch', 30), newReleases: _many('nr', 10));
        strangers += draw(seed, sources, limit: 8)
            .where((i) => i.source == 'new_release')
            .length;
        heard += draw(seed, sources, limit: 8, profile: profile)
            .where((i) => i.id == 'nr0xxxxxxxx')
            .length;
      }
      // About one place in eight for ten unknown releases against the chart,
      // where an equal share would give them one in three.
      expect(strangers, lessThanOrEqualTo(120));
      // The one release by an artist they play is nearly always there.
      expect(heard, greaterThan(80));
    });
  });

  group('ExplorePolicy', () {
    test('a long radio name is cut at its end', () {
      expect(
          ExplorePolicy.reasonLabel(CandidateReason.relatedToListening,
              radioName: 'A Very Long Song Title That Goes On And On'),
          'Because you played A Very Long Song Title That\u2026');
      expect(ExplorePolicy.reasonLabel(CandidateReason.curatedPlaylist),
          'From a curated playlist');
    });

    test('reason map covers pool sources', () {
      expect(ExplorePolicy.reasonFor('account'),
          CandidateReason.nativeRecommendation);
      expect(ExplorePolicy.reasonFor('local_favorites'),
          CandidateReason.favoriteArtist);
      expect(ExplorePolicy.reasonFor('local_history'),
          CandidateReason.recentlyPlayed);
      expect(ExplorePolicy.reasonFor('new_release'),
          CandidateReason.newReleaseArtist);
      expect(ExplorePolicy.reasonFor('mystery_source'),
          CandidateReason.exploration);
    });

    test('discovery tilt caps personal blend below quick picks warm', () {
      final events = List.generate(
          40, (i) => _event('ev0000000$i', 'Artist $i'));
      final hot = TasteProfile.build(events: events);
      final exploreConfig = ExplorePolicy.ranking(hot);
      final qpConfig = RankingConfig.forConfidence(
          hot.personalizationConfidence);
      expect(exploreConfig.weights['personalAffinity']!,
          lessThan(qpConfig.weights['personalAffinity']!));
      expect(exploreConfig.weights['popularity']!,
          greaterThan(qpConfig.weights['popularity']!));
      // Cold start: popularity-heavy, minimal personal.
      final coldConfig = ExplorePolicy.ranking(TasteProfile.build(events: const []));
      expect(coldConfig.weights['popularity']!, greaterThan(0.25));
    });
  });
}
