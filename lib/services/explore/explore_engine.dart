import 'dart:math' as math;

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_policy.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/services/recommendation/candidate_metadata.dart';
import 'package:music_streaming_app/services/recommendation/ranker.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';

/// The radio of one of the listener's songs.
class ExploreRadio {
  const ExploreRadio({
    required this.seedId,
    required this.name,
    required this.tracks,
  });

  /// The song it grew from. Never a pick itself.
  final String seedId;

  /// The song or artist it is called after.
  final String name;
  final List<Track> tracks;
}

/// Source pools for one Explore batch.
class ExploreSources {
  const ExploreSources({
    this.radios = const [],
    this.account = const [],
    this.quickPicks = const [],
    this.favorites = const [],
    this.recentlyPlayed = const [],
    this.regionalChart = const [],
    this.curated = const [],
    this.newReleases = const [],
  });

  final List<ExploreRadio> radios;

  /// The signed-in account's home shelves and personal mixes.
  final List<Track> account;
  final List<Track> quickPicks;
  final List<Track> favorites;
  final List<Track> recentlyPlayed;
  final List<Track> regionalChart;
  final List<Track> curated;
  final List<Track> newReleases;
}

/// A ranked, explained Explore candidate.
class ExploreItem {
  const ExploreItem({
    required this.track,
    required this.reason,
    required this.score,
    required this.source,
    this.radioName,
    this.secondaryReasons = const [],
    this.isExploration = false,
    this.confidence = 0,
  });

  final Track track;
  final CandidateReason reason;
  final List<CandidateReason> secondaryReasons;
  final double score;
  final String source;
  final String? radioName;
  final bool isExploration;
  final double confidence;

  String get id => track.id;

  /// What the card says of why it is here. Exploration is what is left when
  /// there is no reason to give.
  String? get reasonText => reason == CandidateReason.exploration
      ? null
      : ExplorePolicy.reasonLabel(reason, radioName: radioName);
}

class _Candidate {
  _Candidate(this.track, this.tag, this.key, this.radioName);

  Track track;
  final String tag;
  final String key;
  final String? radioName;
  ScoredCandidate? scored;

  String get artist =>
      MusicQualityFilter.primaryArtist(track.artistName).toLowerCase();
}

/// Explore candidate generation on top of the SHARED recommendation
/// stack (DeterministicRanker + TasteProfile). No second engine: the ranker
/// scores, and the batch is drawn from those scores by chance, so that the same
/// pools do not give the same list twice.
class ExploreEngine {
  ExploreEngine({
    this.ranker = const DeterministicRanker(),
    this.filter = const MusicQualityFilter(),
    math.Random? random,
  }) : _random = random ?? math.Random();

  final RecommendationRanker ranker;
  final MusicQualityFilter filter;
  final math.Random _random;

  static final _cyrillic = RegExp(r'[\u0400-\u04FF]');
  static final _arabic = RegExp(r'[\u0600-\u06FF]');
  static final _thai = RegExp(r'[\u0E00-\u0E7F]');

  /// Filters out tracks in unfamiliar scripts (Cyrillic, Arabic, Thai) that the
  /// user has never listened to, preventing random foreign language songs from invading Explore.
  bool _isScriptIncompatible(Track t, TasteProfile profile) {
    final text = '${t.trackName} ${t.artistName}';
    for (final script in [_cyrillic, _arabic, _thai]) {
      if (script.hasMatch(text) && !profile.artists.keys.any(script.hasMatch)) {
        return true;
      }
    }
    return false;
  }

  /// Up to [limit] picks. [exclude] holds ids and song keys that may not come
  /// back; [recent] those shown lately with their age in days, which only come
  /// back when there is nothing else.
  List<ExploreItem> generate({
    required TasteProfile profile,
    required ExploreSources sources,
    Set<String> exclude = const {},
    Map<String, int> recent = const {},
    required int limit,
    required int generation,
  }) {
    final seeds = {for (final r in sources.radios) r.seedId};
    final knownTracks = [...sources.favorites, ...sources.recentlyPlayed];
    final known = {
      for (final t in knownTracks) t.id,
      for (final t in knownTracks) MusicQualityFilter.songKey(t),
    };

    final pool = <String, _Candidate>{}; // by song key
    final ids = <String>{};

    void add(List<Track> tracks, String tag, [String? radioName]) {
      for (final track in tracks) {
        if (!filter.accepts(track)) continue;
        if (_isScriptIncompatible(track, profile)) continue;
        final key = MusicQualityFilter.songKey(track);
        if (seeds.contains(track.id) ||
            exclude.contains(track.id) ||
            exclude.contains(key)) {
          continue;
        }
        final twin = pool[key];
        if (twin != null) {
          // The release's audio over the video of the same song.
          if (MusicQualityFilter.versionRank(track) >
              MusicQualityFilter.versionRank(twin.track)) {
            twin.track = track;
            ids.add(track.id);
          }
          continue;
        }
        if (!ids.add(track.id)) continue;
        pool[key] = _Candidate(track, tag, key, radioName);
      }
    }

    // First wins: the listener's own, then from the most personal to the least.
    add(sources.favorites, 'local_favorites');
    add(sources.recentlyPlayed, 'local_history');
    add(sources.account, 'account');
    for (var i = 0; i < sources.radios.length; i++) {
      add(sources.radios[i].tracks, 'radio:$i', sources.radios[i].name);
    }
    add(sources.regionalChart, 'chart_regional');
    add(sources.newReleases, 'new_release');
    add(sources.quickPicks, 'quick_picks');
    add(sources.curated, 'curated');

    if (pool.isEmpty) return const [];
    _score(pool.values.toList(), profile, sources, limit);

    bool isKnown(_Candidate c) =>
        known.contains(c.track.id) || known.contains(c.key);
    int? shownAge(_Candidate c) => recent[c.track.id] ?? recent[c.key];

    final fresh = <_Candidate>[];
    final freshKnown = <_Candidate>[];
    final shown = <_Candidate>[];
    final shownKnown = <_Candidate>[];
    for (final c in _shuffledByScore(pool.values)) {
      final list = shownAge(c) == null
          ? (isKnown(c) ? freshKnown : fresh)
          : (isKnown(c) ? shownKnown : shown);
      list.add(c);
    }
    // Longest unseen first; among a day's, chance has already ordered them.
    for (final list in [shown, shownKnown]) {
      _stableSort(list, (a, b) => shownAge(b)!.compareTo(shownAge(a)!));
    }

    final quota = math.min(freshKnown.length, limit ~/ 6);
    final picked = <_Candidate>[];
    final overCap = <_Candidate>[];
    final perArtist = <String, int>{};

    void take(Iterable<_Candidate> from, int upTo) {
      for (final c in from) {
        if (picked.length >= upTo) return;
        final count = perArtist[c.artist] ?? 0;
        if (count >= ExplorePolicy.maxPerArtist) {
          overCap.add(c);
          continue;
        }
        perArtist[c.artist] = count + 1;
        picked.add(c);
      }
    }

    take(_interleaved(fresh), limit - quota);
    final songs = picked.length;
    take(freshKnown.take(quota), limit);
    // The pool runs dry: first what was shown longest ago, then more of what is
    // already known, then more by the same artists.
    take(shown, limit);
    take(freshKnown.skip(quota), limit);
    take(shownKnown, limit);
    for (final c in overCap) {
      if (picked.length >= limit) break;
      picked.add(c);
    }

    // Known songs sit among the new ones, never at the front.
    final familiar = [
      for (final c in picked.skip(songs))
        if (isKnown(c)) c
    ];
    final order = [
      for (final c in picked)
        if (!familiar.contains(c)) c
    ];
    for (final c in familiar) {
      final from = math.min(2, order.length);
      order.insert(from + _random.nextInt(order.length - from + 1), c);
    }

    return [for (final c in order) _item(c)];
  }

  /// The ranker's score of every candidate; its own ordering and caps are not
  /// used.
  void _score(List<_Candidate> pool, TasteProfile profile,
      ExploreSources sources, int limit) {
    final chartAt = <String, int>{
      for (var i = 0; i < sources.regionalChart.length; i++)
        sources.regionalChart[i].id: i,
    };
    final byId = {for (final c in pool) c.track.id: c};
    final ranked = ranker.rank(
      candidates: [
        for (final c in pool)
          RichCandidate.fromTrack(
            trackId: c.track.id,
            title: c.track.trackName,
            artistName: c.track.artistName,
            // The ranker's name for what YouTube Music itself recommends.
            source: c.tag == 'account' || c.tag.startsWith('radio:')
                ? 'native_home'
                : c.tag,
            genre: c.track.genre,
            albumName: c.track.albumName,
            durationMs: c.track.durationMs,
            albumArt: c.track.albumArtUrl,
            chartRank: c.tag == 'chart_regional' ? chartAt[c.track.id] : null,
            chartSize: c.tag == 'chart_regional'
                ? sources.regionalChart.length
                : null,
          ),
      ],
      profile: profile,
      config: ExplorePolicy.ranking(profile),
      limit: pool.length,
      generation: 0,
    );
    for (final s in ranked) {
      byId[s.candidate.id]?.scored = s;
    }
  }

  /// A draw without replacement in which a better score comes earlier more
  /// often, not always (Efraimidis-Spirakis).
  List<_Candidate> _shuffledByScore(Iterable<_Candidate> pool) {
    final drawn = [
      for (final c in pool)
        (
          c,
          -math.log(1 - _random.nextDouble()) /
              math.pow(0.15 + (c.scored?.score ?? 0), 2),
        ),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final d in drawn) d.$1];
  }

  /// Takes turns between the sources by their share, so that one long list does
  /// not fill the feed.
  List<_Candidate> _interleaved(List<_Candidate> drawn) {
    final queues = <String, List<_Candidate>>{};
    for (final c in drawn) {
      (queues[c.tag] ??= []).add(c);
    }
    final taken = <String, int>{};
    final out = <_Candidate>[];
    while (out.length < drawn.length) {
      String? next;
      var best = double.infinity;
      for (final tag in queues.keys) {
        if ((taken[tag] ?? 0) >= queues[tag]!.length) continue;
        // Chance settles who goes first among equals.
        final turn = ((taken[tag] ?? 0) + _random.nextDouble()) /
            ExplorePolicy.shareOf(tag);
        if (turn < best) {
          best = turn;
          next = tag;
        }
      }
      out.add(queues[next]![taken[next] ?? 0]);
      taken[next!] = (taken[next] ?? 0) + 1;
    }
    return out;
  }

  static void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
    final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])]
      ..sort((a, b) {
        final c = compare(a.$2, b.$2);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    list
      ..clear()
      ..addAll(indexed.map((e) => e.$2));
  }

  ExploreItem _item(_Candidate c) {
    final s = c.scored;
    final tag = c.tag.startsWith('radio:') ? 'radio' : c.tag;
    return ExploreItem(
      track: c.track,
      reason: ExplorePolicy.reasonFor(tag),
      radioName: c.radioName,
      secondaryReasons: s == null ? const [] : _secondaryReasons(s),
      score: s?.score ?? 0,
      confidence: s?.confidence ?? 0,
      source: tag,
      isExploration: s?.isExploration ?? false,
    );
  }

  List<CandidateReason> _secondaryReasons(ScoredCandidate scored) {
    final f = scored.features;
    final reasons = <CandidateReason>[];
    if ((f['favorite'] ?? 0) > 0) reasons.add(CandidateReason.favoriteArtist);
    if ((f['searchFollowup'] ?? 0) > 0) {
      reasons.add(CandidateReason.searchFollowup);
    }
    if ((f['freshness'] ?? 0) > 0) {
      reasons.add(CandidateReason.newReleaseArtist);
    }
    if (scored.isExploration) reasons.add(CandidateReason.exploration);
    return reasons;
  }
}
