import 'dart:convert';

import '../../models/track.dart';
import '../../presentation/home/home_presentation.dart' show homeItemToTrack;
import '../../presentation/home/home_shelf_plan.dart';
import '../explore/music_quality_filter.dart';
import '../recommendation/candidate.dart';
import '../recommendation/quick_picks_engine.dart';
import 'home_charts.dart';
import 'home_models.dart';
import 'home_taste.dart';

/// Only these two jobs are replaced. Other editorial shelves are filtered
/// through [HomeTaste] rather than passed straight through from YouTube.
bool isHomeChart(HomeSection shelf) => isHomeChartShelf(shelf);

bool hasPersonalSongs(HomeSection shelf) =>
    !isHomeChart(shelf) &&
    (shelfRoleOf(shelf) != null || isPersonalMixShelf(shelf)) &&
    shelf.items.isNotEmpty;

String? personalMix(HomeFeed feed) {
  for (final shelf in feed.sections.where(isPersonalMixShelf)) {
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
                headerBrowseId: shelf.headerBrowseId,
                items: [
                  for (final t in quick) HomeTaste.itemFromTrack(t),
                ],
              ),
      ],
      fetchedAt: feed.fetchedAt,
      source: feed.source,
      continuationToken: feed.continuationToken,
      filtered: feed.filtered,
    );

class HomePicks {
  const HomePicks({
    this.quick = const [],
    this.trending = const [],
    this.newReleases = const [],
    this.sections = const [],
  });

  final List<QuickPickCandidate> quick;
  final List<Track> trending;
  final List<Track> newReleases;
  final List<HomeSection> sections;

  static const int _snapshotVersion = 2;

  String encode() => jsonEncode({
        'v': _snapshotVersion,
        'quick': [for (final c in quick) c.track.toJson()],
        'trending': [for (final t in trending) t.toJson()],
        'newReleases': [for (final t in newReleases) t.toJson()],
        'sections': [for (final s in sections) s.toJson()],
      });

  static HomePicks decode(String raw) {
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) return const HomePicks();
    // Reject legacy 1.3.1 snapshots that lack taste-filtered sections.
    if (json['v'] != _snapshotVersion) return const HomePicks();
    return HomePicks(
      quick: [
        for (final t in (json['quick'] as List? ?? const []))
          QuickPickCandidate(
              track: Track.fromJson(t),
              score: 0,
              reason: CandidateReason.nativeRecommendation),
      ],
      trending: [
        for (final t in (json['trending'] as List? ?? const []))
          Track.fromJson(t),
      ],
      newReleases: [
        for (final t in (json['newReleases'] as List? ?? const []))
          Track.fromJson(t),
      ],
      sections: [
        for (final s in (json['sections'] as List? ?? const []))
          if (s is Map<String, dynamic>) HomeSection.fromJson(s),
      ],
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
    this.newReleases = const [],
    this.checkingRegion = false,
    this.regional = const HomeCharts(),
    this.outside = const HomeCharts(),
    this.global = const [],
    this.previous = const HomePicks(),
    this.skipped = const {},
    this.preferredLanguages = const {},
    this.preferredCountries = const {},
    this.connectionCountry,
    this.knownCollectionTracks = const {},
    this.pagedSectionIds = const {},
  });

  final int day;
  final bool signedIn;
  final bool checkingRegion;
  final List<HomeSection> shelves;
  final List<Track> history, likes, related, mix, global, newReleases;
  final HomeCharts regional, outside;
  final HomePicks previous;
  final Set<String> skipped;
  final Set<String> preferredLanguages;
  final Set<String> preferredCountries;
  final String? connectionCountry;
  final Map<String, List<Track>> knownCollectionTracks;
  final Set<String> pagedSectionIds;

  Iterable<Track> _daily(List<Track> tracks) =>
      HomeTaste.dailyRotate(tracks, day);

  static HomePicks select(HomePickSources input) => input._select();

  HomePicks _select() {
    final account = <Track>[];
    final replay = <Track>[];
    if (signedIn) {
      for (final shelf in shelves) {
        if (isHomeChart(shelf) || shelf.provenance == 'new_release') continue;
        final role = shelfRoleOf(shelf);
        if (role == null && !isPersonalMixShelf(shelf)) continue;
        final pool = role == HomeShelfRole.history ? replay : account;
        pool.addAll(shelf.items
            .where((i) => i.isPlayable)
            .map(homeItemToTrack)
            .nonNulls
            .where((t) => HomeTaste.isCleanSong(t)));
      }
      account.addAll(mix.where((t) => HomeTaste.isCleanSong(t)));
    }
    final local = [...history, ...likes]
        .where((t) =>
            !skipped.contains(t.id) && HomeTaste.isCleanSong(t, played: true))
        .toList();
    final familiar = [...replay, ...local];

    // Single shared taste/regional/quality ruleset for every Home row.
    final effectiveCountry =
        connectionCountry ?? HomeTaste.countryFromShelves(shelves);
    final taste = HomeTaste(
      signedIn: signedIn,
      familiar: familiar,
      likes: likes,
      regional: regional,
      outside: outside,
      global: global,
      checkingRegion: checkingRegion,
      skipped: skipped,
      preferredLanguages: preferredLanguages,
      preferredCountries: preferredCountries,
      connectionCountry: effectiveCountry,
      knownCollectionTracks: knownCollectionTracks,
    );

    final discoveries = [
      ...account,
      if (local.isNotEmpty) ...related.where((t) => HomeTaste.isCleanSong(t)),
    ]
        .where((t) =>
            !skipped.contains(t.id) &&
            taste.matchesTrack(t) &&
            (!checkingRegion || taste.knownTrack(t)))
        .toList();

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
      _daily(discoveries.where(taste.knownTrack).toList()).iterator,
      _daily(replay.where((t) => !skipped.contains(t.id)).toList()).iterator,
      _daily(local).iterator,
      _daily(discoveries.where((t) => !taste.knownTrack(t)).toList())
          .take(taste.artists.isEmpty ? 8 : 2)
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
            HomeTaste.isCleanSong(c.track,
                played: localIds.contains(c.track.id)) &&
            taste.matchesTrack(c.track) &&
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
        if (skipped.contains(t.id) || !HomeTaste.isCleanSong(t)) continue;
        final key = MusicQualityFilter.songKey(t);
        if (!seenIds.add(t.id) || !seenKeys.add(key)) continue;
        if (!taste.matchesTrack(t)) {
          rejected++;
          continue;
        }
        found.addAll(HomeTaste.artistsOfTrack(t).where(taste.artists.contains));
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
        chart.addAll(list.rows
            .where((t) => taste.knownTrack(t) == familiarFirst)
            .where(admit)
            .take(20 - start));
        // Keep the guest chart intact and never rotate a discovery
        // ahead of a familiar artist or across a chart boundary.
        if (taste.artists.isNotEmpty && chart.length > start + 1) {
          chart.setAll(start, _daily(chart.skip(start).take(5).toList()));
        }
        if (chart.length == 20) break;
      }
      if (chart.length == 20) break;
    }
    if (chart.isEmpty) {
      chart.addAll(previous.trending.where((t) =>
          !skipped.contains(t.id) &&
          HomeTaste.isCleanSong(t) &&
          taste.matchesTrack(t) &&
          admit(t)));
    }

    // New releases: played artists first, then current global/language releases.
    final nativeReleaseItems = [
      for (final s in shelves)
        if (isNewReleasesShelf(s)) ...s.items,
    ];
    final selectedReleaseItems = taste.selectNewReleases(
      day: day,
      nativeItems: nativeReleaseItems,
      rawNewReleases: newReleases,
      localIds: localIds,
    );
    var selectedNewReleases = [
      for (final item in selectedReleaseItems) HomeTaste.trackFromItem(item),
    ];
    if (selectedNewReleases.isEmpty && previous.newReleases.isNotEmpty) {
      selectedNewReleases = previous.newReleases
          .where((t) => taste.matchesHomeItem(HomeTaste.itemFromTrack(t),
              isNewRelease: true, localIds: localIds))
          .toList();
    }

    // Every other Home row follows the same taste, spam, dedupe and 4-item
    // floor rules (refill from played artists' new releases first, else drop).
    var sections = taste.filterSections(
      shelves: shelves,
      day: day,
      quick: [for (final c in quick) c.track],
      filteredNewReleases: selectedReleaseItems,
      accountSongs: account,
      relatedSongs: related,
      mixSongs: mix,
      localIds: localIds,
      trending: chart,
      pagedSectionIds: pagedSectionIds,
    );
    if (sections.isEmpty && shelves.isEmpty && previous.sections.isNotEmpty) {
      sections = taste.filterSections(
        shelves: previous.sections,
        day: day,
        quick: [for (final c in quick) c.track],
        filteredNewReleases: selectedReleaseItems,
        accountSongs: account,
        relatedSongs: related,
        mixSongs: mix,
        localIds: localIds,
        trending: chart,
        pagedSectionIds: pagedSectionIds,
      );
    }

    return HomePicks(
      quick: quick,
      trending: chart,
      newReleases: selectedNewReleases,
      sections: sections,
    );
  }
}
