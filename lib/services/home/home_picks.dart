import 'dart:convert';

import '../../models/track.dart';
import '../../presentation/home/home_presentation.dart' show homeItemToTrack;
import '../../presentation/home/home_shelf_plan.dart';
import '../explore/music_quality_filter.dart';
import '../recommendation/candidate.dart';
import '../recommendation/quick_picks_engine.dart';
import 'home_charts.dart';
import 'home_models.dart';

/// Only these two jobs are replaced. Other editorial shelves can still
/// legitimately share songs with each other.
bool isHomeChart(HomeSection shelf) =>
    shelf.provenance == 'chart' ||
    SectionIdentity.semanticSlug(shelf) == 'trending' ||
    SectionIdentity.normalizedTitle(shelf.title).startsWith('trending ');

bool _isMix(HomeSection shelf) {
  final name = SectionIdentity.normalizedTitle(shelf.title);
  return name == 'mixed for you' ||
      name == 'mixes for you' ||
      name == 'made for you' ||
      name == 'your mixes';
}

bool hasPersonalSongs(HomeSection shelf) =>
    !isHomeChart(shelf) &&
    (shelfRoleOf(shelf) != null || _isMix(shelf)) &&
    shelf.items.isNotEmpty;

String? personalMix(HomeFeed feed) {
  for (final shelf in feed.sections.where(_isMix)) {
    if (shelf.provenance == 'chart') continue;
    for (final item in shelf.items) {
      final id = item.browseId?.replaceFirst(RegExp('^VL'), '');
      if (id != null &&
          id.startsWith('RD') &&
          !id.startsWith('RDCLAK') &&
          !id.startsWith('RDAMVM')) {
        return id;
      }
    }
  }
  return null;
}

/// Keep the native position and view toggle, but never send the unranked
/// rows to the hero or either theme. Trending has its own See all route.
HomeFeed displayHome(HomeFeed feed, List<Track> quick) => HomeFeed(
      sections: [
        for (final shelf in feed.sections)
          if (!isHomeChart(shelf))
            if (shelfRoleOf(shelf) != HomeShelfRole.quickPicks)
              shelf
            else
              HomeSection(
                id: shelf.id,
                title: shelf.title,
                presentation: shelf.presentation,
                provenance: shelf.provenance,
                items: [
                  for (final t in quick)
                    HomeItem(
                        id: t.id,
                        videoId: t.id,
                        title: t.trackName,
                        subtitle: t.artistName,
                        artworkUrl: t.albumArtUrl,
                        contentType: HomeContentType.song,
                        videoType: t.videoType,
                        artistChannel: t.artistChannel,
                        durationMs: t.durationMs,
                        albumId: t.albumId),
                ],
              ),
      ],
      fetchedAt: feed.fetchedAt,
      source: feed.source,
      continuationToken: feed.continuationToken,
    );

class HomePicks {
  const HomePicks({this.quick = const [], this.trending = const []});
  final List<QuickPickCandidate> quick;
  final List<Track> trending;

  String encode() => jsonEncode({
        'quick': [for (final c in quick) c.track.toJson()],
        'trending': [for (final t in trending) t.toJson()],
      });

  static HomePicks decode(String raw) {
    final json = jsonDecode(raw);
    return HomePicks(
      quick: [
        for (final t in json['quick'])
          QuickPickCandidate(
              track: Track.fromJson(t),
              score: 0,
              reason: CandidateReason.nativeRecommendation),
      ],
      trending: [for (final t in json['trending']) Track.fromJson(t)],
    );
  }
}

/// Bounded input for one background pass. No service, player or widget
/// travels to the worker. Related songs are taken before For you adds Home.
class HomePickSources {
  const HomePickSources({
    required this.day,
    required this.signedIn,
    this.shelves = const [],
    this.history = const [],
    this.likes = const [],
    this.related = const [],
    this.mix = const [],
    this.checkingRegion = false,
    this.regional = const HomeCharts(),
    this.outside = const HomeCharts(),
    this.global = const [],
    this.previous = const HomePicks(),
    this.skipped = const {},
  });

  final int day;
  final bool signedIn;
  final bool checkingRegion;
  final List<HomeSection> shelves;
  final List<Track> history, likes, related, mix, global;
  final HomeCharts regional, outside;
  final HomePicks previous;
  final Set<String> skipped;

  static const _quality = MusicQualityFilter(requireCover: false);

  static bool _song(Track t, {bool played = false}) {
    if (!isStreamableTrack(t) ||
        !_quality.accepts(t) ||
        t.artistChannel == false) {
      return false;
    }
    return switch (t.videoType) {
      MusicQualityFilter.atv ||
      MusicQualityFilter.officialSource ||
      MusicQualityFilter.omv =>
        true,
      // Older local history lacks the endpoint. For an unfamiliar song
      // require an actual link, not a channel name claiming "official".
      null => played || t.artistChannel == true || t.albumId != null,
      _ => false,
    };
  }

  static Iterable<String> _artists(Track t) => t.artistName
      .split(RegExp(r',|\s&\s'))
      .map((a) => MusicQualityFilter.primaryArtist(a).toLowerCase())
      .where((a) => a.isNotEmpty);

  Iterable<Track> _daily(List<Track> tracks) sync* {
    if (tracks.isEmpty) return;
    final offset = day % tracks.length;
    yield* tracks.skip(offset);
    yield* tracks.take(offset);
  }

  static HomePicks select(HomePickSources input) => input._select();

  HomePicks _select() {
    final account = <Track>[];
    final replay = <Track>[];
    if (signedIn) {
      for (final shelf in shelves) {
        if (isHomeChart(shelf) || shelf.provenance == 'new_release') continue;
        final role = shelfRoleOf(shelf);
        if (role == null && !_isMix(shelf)) continue;
        final pool = role == HomeShelfRole.history ? replay : account;
        pool.addAll(shelf.items
            .where((i) => i.isPlayable)
            .map(homeItemToTrack)
            .nonNulls
            .where((t) => _song(t)));
      }
      account.addAll(mix.where((t) => _song(t)));
    }
    final local = [...history, ...likes]
        .where((t) => !skipped.contains(t.id) && _song(t, played: true))
        .toList();
    final familiar = [...replay, ...local];
    final artists = familiar.expand(_artists).toSet();
    bool known(Track t) => _artists(t).any(artists.contains);

    // One boundary for both jobs. A regional hit may also appear on
    // Global, in radio or under a personal title, with another video id.
    final localCharts = [...regional.songs, ...regional.videos];
    final languages = regional.languages.expand((list) => list);
    final regionalKeys = localCharts.map(MusicQualityFilter.songKey).toSet();
    final regionalIds = localCharts.map((t) => t.id).toSet();
    final languageKeys = languages.map(MusicQualityFilter.songKey).toSet();
    final languageIds = languages.map((t) => t.id).toSet();

    // One play of a viral song is not a taste. A local hit needs an artist
    // who is liked or played twice, or local music as a fair share of it all.
    final plays = {for (final t in familiar) MusicQualityFilter.songKey(t): t};
    final songsBy = <String, int>{};
    for (final t in plays.values) {
      for (final a in _artists(t).toSet()) {
        songsBy[a] = (songsBy[a] ?? 0) + 1;
      }
    }
    final liked = likes.expand(_artists).toSet();
    final localArtists = localCharts.expand(_artists).toSet();
    final localPlays =
        plays.values.where((t) => _artists(t).any(localArtists.contains)).length;
    final playsLocal = localPlays * 5 >= plays.length;
    bool chosen(Track t) => _artists(t).any((a) =>
        liked.contains(a) ||
        (songsBy[a] ?? 0) >= 2 ||
        (playsLocal && artists.contains(a)));

    final wholeChart = playsLocal && plays.isNotEmpty && !regional.manyLanguages;
    bool matches(Track t) {
      if (wholeChart || languageIds.contains(t.id)) return true;
      final key = MusicQualityFilter.songKey(t);
      return languageKeys.contains(key) ||
          (!regionalIds.contains(t.id) && !regionalKeys.contains(key)) ||
          chosen(t);
    }

    final discoveries = [
      ...account,
      if (local.isNotEmpty) ...related.where((t) => _song(t)),
    ].where((t) => !skipped.contains(t.id) && matches(t) &&
        (!checkingRegion || known(t))).toList();
    final quick = <QuickPickCandidate>[];
    final ids = <String>{};
    final songs = <String>{};
    final counts = <String, int>{};
    bool admit(Track track) {
      final artist =
          MusicQualityFilter.primaryArtist(track.artistName).toLowerCase();
      final key = MusicQualityFilter.songKey(track);
      if ((counts[artist] ?? 0) >= 2 ||
          ids.contains(track.id) ||
          songs.contains(key)) {
        return false;
      }
      counts[artist] = (counts[artist] ?? 0) + 1;
      ids.add(track.id);
      songs.add(key);
      return true;
    }

    // Each pass offers something new and something familiar. With
    // listening evidence, leave only two slots for unfamiliar acts.
    final streams = [
      _daily(discoveries.where(known).toList()).iterator,
      _daily(replay.where((t) => !skipped.contains(t.id)).toList()).iterator,
      _daily(local).iterator,
      _daily(discoveries.where((t) => !known(t)).toList())
          .take(artists.isEmpty ? 8 : 2)
          .iterator,
    ];
    final localIds = local.map((t) => t.id).toSet();
    final hasSavedSuggestions =
        previous.quick.any((c) => !localIds.contains(c.track.id));
    if (discoveries.isEmpty &&
        replay.isEmpty &&
        hasSavedSuggestions &&
        (signedIn || local.isNotEmpty)) {
      for (final c in previous.quick) {
        if (!skipped.contains(c.track.id) &&
            _song(c.track, played: localIds.contains(c.track.id)) &&
            matches(c.track) &&
            admit(c.track)) {
          quick.add(c);
        }
      }
    }
    while (quick.length < 8) {
      final before = quick.length;
      for (final stream in streams) {
        if (quick.length >= 8) break;
        while (stream.moveNext()) {
          final t = stream.current;
          if (!admit(t)) continue;
          quick.add(QuickPickCandidate(
            track: t,
            score: 1 - quick.length / 8,
            reason: familiar.contains(t)
                ? CandidateReason.recentlyPlayed
                : account.contains(t)
                    ? CandidateReason.nativeRecommendation
                    : CandidateReason.relatedToListening,
          ));
          break;
        }
      }
      if (before == quick.length) break;
    }

    // Familiar artists lead from every chart. What fills the rest comes
    // first from the chart with the smallest share of rows outside the
    // listener's taste, then from the one with more of their artists.
    // Preserve source order on an exact tie.
    counts.clear();
    final charts = [
      ...regional.languages,
      global,
      [...outside.current, ...outside.preferred],
      regional.preferred,
      if (regional.songs.isNotEmpty) regional.videos,
    ];
    final ranked =
        <({int score, int rejected, int total, int index, List<Track> rows})>[];
    for (final (index, list) in charts.indexed) {
      final rows = <Track>[];
      final found = <String>{};
      final seenIds = <String>{};
      final seenKeys = <String>{};
      var rejected = 0;
      for (final t in list) {
        if (skipped.contains(t.id) || !_song(t)) continue;
        final key = MusicQualityFilter.songKey(t);
        if (!seenIds.add(t.id) || !seenKeys.add(key)) continue;
        if (!matches(t)) {
          rejected++;
          continue;
        }
        found.addAll(_artists(t).where(artists.contains));
        rows.add(t);
      }
      if (rows.isNotEmpty) {
        ranked.add((
          score: found.length,
          rejected: rejected,
          total: rows.length + rejected,
          index: index,
          rows: rows,
        ));
      }
    }
    ranked.sort((a, b) {
      final overlap = (a.rejected * b.total).compareTo(b.rejected * a.total);
      if (overlap != 0) return overlap;
      if (a.score != b.score) return b.score.compareTo(a.score);
      return a.index.compareTo(b.index);
    });

    final chart = <Track>[];
    for (final familiarFirst in [true, false]) {
      for (final list in ranked) {
        final start = chart.length;
        chart.addAll(list.rows.where((t) => known(t) == familiarFirst)
            .where(admit).take(20 - start));
        // Keep the guest chart intact and never rotate a discovery
        // ahead of a familiar artist or across a chart boundary.
        if (artists.isNotEmpty && chart.length > start + 1) {
          chart.setAll(start, _daily(chart.skip(start).take(5).toList()));
        }
        if (chart.length == 20) break;
      }
      if (chart.length == 20) break;
    }
    if (chart.isEmpty) {
      chart.addAll(previous.trending.where((t) =>
          !skipped.contains(t.id) && _song(t) && matches(t) && admit(t)));
    }
    return HomePicks(quick: quick, trending: chart);
  }
}
