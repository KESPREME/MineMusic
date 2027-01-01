import '../../models/track.dart';
import '../../presentation/home/home_presentation.dart' show homeItemToTrack;
import '../../presentation/home/home_shelf_plan.dart';
import '../explore/music_quality_filter.dart';
import 'home_charts.dart';
import 'home_models.dart';

/// Minimum number of items a surviving Home shelf may display.
const int kMinHomeRowItems = 4;

/// Maximum number of items a Home shelf keeps (matches HomeComposer budget).
const int kMaxHomeRowItems = 12;

/// Only these two jobs are replaced by dedicated sections.
bool isHomeChartShelf(HomeSection shelf) =>
    shelf.provenance == 'chart' ||
    (shelf.headerBrowseId?.startsWith('FEmusic_charts') ?? false) ||
    SectionIdentity.semanticSlug(shelf) == 'trending' ||
    SectionIdentity.normalizedTitle(shelf.title).startsWith('trending ');

/// Account-generated personal mixes (NOT generic YouTube "Song mixes").
/// Checks source item metadata (YTM's `RDTMAK*` personal mix ids) before
/// English titles so localised feeds stay recognised.
bool isPersonalMixShelf(HomeSection shelf) {
  if (shelf.items.isNotEmpty) {
    final personalMixItems = shelf.items.where((i) {
      final id = (i.browseId ?? i.id).replaceFirst(RegExp('^VL'), '');
      return id.startsWith('RDTMAK');
    }).length;
    if (personalMixItems > 0 && personalMixItems * 2 >= shelf.items.length) {
      return true;
    }
  }
  final name = SectionIdentity.normalizedTitle(shelf.title);
  return name == 'mixed for you' ||
      name == 'mixes for you' ||
      name == 'made for you' ||
      name == 'your mixes' ||
      name == 'replay mix' ||
      name == 'my mix' ||
      name == 'my supermix' ||
      name == 'supermix' ||
      name == 'archive mix' ||
      name == 'discover mix' ||
      name == 'new release mix';
}

bool isNewReleasesShelf(HomeSection shelf) {
  if (shelf.provenance == 'new_release') return true;
  if (shelf.headerBrowseId?.startsWith('FEmusic_new_releases') ?? false) {
    return true;
  }
  if (SectionIdentity.semanticSlug(shelf) == 'new_releases') return true;
  final name = SectionIdentity.normalizedTitle(shelf.title);
  return name == 'new releases' ||
      name == 'new release' ||
      name == 'new albums & singles' ||
      name == 'new albums and singles' ||
      name.startsWith('new releases ');
}

/// Shared taste, language, regional, and quality rules used by every Home row
/// (Quick picks, Trending, New releases, Song mixes, fallback, continuations).
///
/// Pure and isolate-safe: takes only plain models, no services or widgets.
class HomeTaste {
  HomeTaste({
    required this.signedIn,
    required List<Track> familiar,
    required List<Track> likes,
    required this.regional,
    required this.outside,
    required this.global,
    this.checkingRegion = false,
    this.skipped = const {},
    this.preferredLanguages = const {},
    this.preferredCountries = const {},
    this.connectionCountry,
    this.knownCollectionTracks = const {},
  })  : _familiar = familiar,
        _likes = likes {
    artists = familiar.expand(artistsOfTrack).toSet();
    likedArtists = likes.expand(artistsOfTrack).toSet();

    final localCharts = [...regional.songs, ...regional.videos];
    localArtists = localCharts.expand(artistsOfTrack).toSet();
    regionalIds = localCharts.map((t) => t.id).toSet();
    regionalKeys = localCharts.map(MusicQualityFilter.songKey).toSet();

    final langTracks = regional.languages.expand((list) => list).toList();
    languageIds = langTracks.map((t) => t.id).toSet();
    languageKeys = langTracks.map(MusicQualityFilter.songKey).toSet();
    languageArtists = langTracks.expand(artistsOfTrack).toSet();

    final plays = {for (final t in familiar) MusicQualityFilter.songKey(t): t};
    distinctPlayedSongs = plays.length;
    final byArtist = <String, int>{};
    for (final t in plays.values) {
      for (final a in artistsOfTrack(t).toSet()) {
        byArtist[a] = (byArtist[a] ?? 0) + 1;
      }
    }
    songsBy = byArtist;

    final localPlays = plays.values
        .where((t) => artistsOfTrack(t).any(localArtists.contains))
        .length;
    playsLocal = plays.isNotEmpty && localPlays * 5 >= plays.length;

    final conn = connectionCountry?.trim().toUpperCase();
    final isForeignOrMulti = regional.manyLanguages ||
        (conn != null &&
            (_multiLanguageCountries.contains(conn) ||
                (preferredCountries.isNotEmpty &&
                    !preferredCountries.contains(conn))));
    // A country we could not read is no evidence that local uploads fit.
    foreignOrMultiMarket = isForeignOrMulti || conn == null;
    wholeChart = playsLocal && !isForeignOrMulti;

    outsideArtists = [...outside.current, ...outside.preferred]
        .where((t) => isCleanSong(t) && matchesTrack(t))
        .expand(artistsOfTrack)
        .toSet();

    trustedChartArtists = {
      ...outsideArtists,
      ...languageArtists,
      if (wholeChart) ...localArtists,
      ...global
          .where((t) => isCleanSong(t) && matchesTrack(t))
          .expand(artistsOfTrack),
    };

    allowedScripts = _computeAllowedScripts(
      preferredLanguages: preferredLanguages,
      familiar: familiar,
      langTracks: langTracks,
      localCharts: localCharts,
    );
  }

  static const Set<String> _multiLanguageCountries = {
    'IN', 'PK', 'NG', 'ZA', 'PH', 'ID', 'MY', 'SG', 'BE', 'CH', 'CA',
  };

  static const MusicQualityFilter quality =
      MusicQualityFilter(requireCover: false);

  final bool signedIn;
  final bool checkingRegion;
  final HomeCharts regional;
  final HomeCharts outside;
  final List<Track> global;
  final Set<String> skipped;
  final Set<String> preferredLanguages;
  final Set<String> preferredCountries;
  final String? connectionCountry;
  final Map<String, List<Track>> knownCollectionTracks;
  final List<Track> _familiar;
  final List<Track> _likes;

  late final int distinctPlayedSongs;
  late final Set<String> artists;
  late final Set<String> likedArtists;
  late final Map<String, int> songsBy;
  late final Set<String> localArtists;
  late final Set<String> regionalIds;
  late final Set<String> regionalKeys;
  late final Set<String> languageIds;
  late final Set<String> languageKeys;
  late final Set<String> languageArtists;
  late final Set<String> outsideArtists;
  late final Set<String> trustedChartArtists;
  late final Set<String> allowedScripts;
  late final bool playsLocal;
  late final bool foreignOrMultiMarket;
  late final bool wholeChart;

  bool get hasTaste => artists.isNotEmpty || likedArtists.isNotEmpty;

  /// Whether [t] is a clean, playable song (same gate as HomePickSources).
  static bool isCleanSong(Track t, {bool played = false}) {
    if (!isStreamableTrack(t) ||
        !quality.accepts(t) ||
        t.artistChannel == false) {
      return false;
    }
    return switch (t.videoType) {
      MusicQualityFilter.atv ||
      MusicQualityFilter.officialSource ||
      MusicQualityFilter.omv =>
        true,
      null => played || t.artistChannel == true || t.albumId != null,
      _ => false,
    };
  }

  /// Normalised lowercase artist tokens for a [Track].
  static Iterable<String> artistsOfTrack(Track t) =>
      splitArtists(t.artistName);

  static final RegExp _artistSplit =
      RegExp(r',|\s&\s|\s+feat\.?\s+|\s+ft\.?\s+', caseSensitive: false);
  static final RegExp _andMore =
      RegExp(r'\s+and\s+more$', caseSensitive: false);
  static final RegExp _nonArtistSegment = RegExp(
    r'^(album|single|ep|playlist|mix|song|video|artist|youtube\s+music|'
    r'auto-generated|various\s+artists|'
    r'(19|20)\d{2}|'
    r'\d{1,3}:\d{2}(:\d{2})?|'
    r'[\d,.]+\s*[kmb]?\s*(songs?|tracks?|plays?|views?|streams?|listeners?|subscribers?))$',
    caseSensitive: false,
  );

  static Iterable<String> splitArtists(String raw) {
    final cleaned = raw.replaceAll(_andMore, '').trim();
    if (cleaned.isEmpty) return const [];
    return cleaned
        .split(_artistSplit)
        .map((a) => MusicQualityFilter.primaryArtist(a).toLowerCase())
        .where((a) => a.isNotEmpty && !_nonArtistSegment.hasMatch(a));
  }

  /// Artist credits extracted from a [HomeItem] without network calls.
  static List<String> artistsOfItem(HomeItem item) {
    final out = <String>[];
    final seen = <String>{};
    void addAll(String raw) {
      for (final seg in raw.split(RegExp(r'\s*[•·|]\s*'))) {
        final trimmed = seg.trim();
        if (trimmed.isEmpty || _nonArtistSegment.hasMatch(trimmed)) continue;
        for (final a in splitArtists(trimmed)) {
          if (seen.add(a)) out.add(a);
        }
      }
    }

    if (item.artists.isNotEmpty) {
      for (final a in item.artists) {
        addAll(a);
      }
    }
    if (out.isEmpty && item.subtitle.isNotEmpty) {
      addAll(item.subtitle);
    }
    return out;
  }

  /// Whether an album, playlist, or mix item passes spam and non-music checks.
  static bool isCleanCollection(HomeItem item) {
    if (item.id.isEmpty || item.title.trim().isEmpty) return false;
    if (item.contentType == HomeContentType.unknown) return false;
    if (item.artistChannel == false) return false;
    if (item.videoType == MusicQualityFilter.ugc ||
        item.videoType == MusicQualityFilter.podcast) {
      return false;
    }
    final artistHint =
        item.artists.isNotEmpty ? item.artists.join(', ') : item.subtitle;
    if (MusicQualityFilter.isSpamOrNonMusicText(item.title,
        artist: artistHint)) {
      return false;
    }
    return true;
  }

  /// Whether any [HomeItem] passes quality / spam / non-music checks.
  static bool isCleanItem(
    HomeItem item, {
    bool played = false,
    bool personalShelf = false,
  }) {
    if (item.id.isEmpty || item.title.trim().isEmpty) return false;
    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final track = homeItemToTrack(item);
      if (track == null) return false;
      final allowUnannotated =
          played || (personalShelf && item.videoType == null && item.artistChannel != false);
      return isCleanSong(track, played: allowUnannotated);
    }
    return isCleanCollection(item);
  }

  bool knownArtist(String artist) => artists.contains(artist);

  /// An artist the listener genuinely chose (not a single stray play).
  bool chosenArtist(String artist) =>
      likedArtists.contains(artist) ||
      (songsBy[artist] ?? 0) >= 2 ||
      (playsLocal && localArtists.contains(artist) && artists.contains(artist));

  /// One song of an artist is never taste for YouTube rows: only [chosenArtist]
  /// counts, except when total history has fewer than 8 distinct songs (where
  /// every non-regional played artist counts).
  bool playedArtist(String artist) =>
      chosenArtist(artist) ||
      (distinctPlayedSongs < 8 &&
          artists.contains(artist) &&
          !localArtists.contains(artist));

  bool knownTrack(Track t) => artistsOfTrack(t).any(knownArtist);

  bool chosenTrack(Track t) => artistsOfTrack(t).any(chosenArtist);

  /// Core track taste boundary shared with Quick picks and Trending.
  bool matchesTrack(Track t) {
    if (wholeChart || languageIds.contains(t.id)) return true;
    final key = MusicQualityFilter.songKey(t);
    return languageKeys.contains(key) ||
        (!regionalIds.contains(t.id) && !regionalKeys.contains(key)) ||
        chosenTrack(t);
  }

  /// Whether [artist] belongs to a regional chart the listener has NOT chosen.
  bool isRejectedRegionalArtist(String artist) =>
      localArtists.contains(artist) &&
      !wholeChart &&
      !chosenArtist(artist) &&
      !languageArtists.contains(artist) &&
      !outsideArtists.contains(artist);

  /// Whether [shelf] is genuinely the signed-in account's own shelf:
  /// Listen again, its personal mixes, From your library, or Similar to an
  /// artist the listener actually plays.
  ///
  /// Uses language-independent source metadata (header browseId, item browseId
  /// prefixes) before falling back to English titles/straplines because
  /// `FEmusic_home` is requested in the phone's locale (`hl`).
  bool isPersonalShelf(HomeSection shelf) {
    if (!signedIn) return false;
    if (isHomeChartShelf(shelf) || isNewReleasesShelf(shelf)) return false;

    final hb = shelf.headerBrowseId;
    if (hb != null && hb.isNotEmpty) {
      if (_personalHeaderBrowseIds.contains(hb) ||
          hb.startsWith('FEmusic_library_')) {
        return true;
      }
      // Localised "Similar to [Artist]" / "More from [Artist]" where the
      // header links directly to the artist's UC... channel page.
      if (hb.startsWith('UC')) {
        final artist =
            MusicQualityFilter.primaryArtist(shelf.title).toLowerCase();
        if (artist.isNotEmpty) return playedArtist(artist);
      }
    }

    // Account's Liked Music playlist (`VLLM` / `LM`) inside a library shelf.
    if (shelf.items.any((i) {
      final b = i.browseId ?? i.id;
      return b == 'VLLM' || b == 'LM';
    })) {
      return true;
    }

    final role = shelfRoleOf(shelf);
    if (role == HomeShelfRole.history) return true;
    if (isPersonalMixShelf(shelf)) return true;

    final name = SectionIdentity.normalizedTitle(shelf.title);
    final sub = shelf.sourceSubtitle == null
        ? ''
        : SectionIdentity.normalizedTitle(shelf.sourceSubtitle!);

    if (_libraryTitles.contains(name) || sub == 'from your library') {
      return true;
    }

    // "Similar to [Artist]" / "Because you listened to [Artist]" / "More from [Artist]"
    final refArtist = _referencedArtist(name, sub);
    if (refArtist != null) {
      return playedArtist(refArtist);
    }

    return false;
  }

  static const Set<String> _personalHeaderBrowseIds = {
    'FEmusic_history',
    'FEmusic_listen_again',
    'FEmusic_library_landing',
    'FEmusic_liked_playlists',
    'FEmusic_liked_videos',
    'LM',
    'VLLM',
  };

  static const Set<String> _libraryTitles = {
    'from your library',
    'your library',
    'your playlists',
    'your favorites',
    'your favourites',
    'your albums',
    'your artists',
    'your likes',
    'liked music',
    'forgotten favorites',
    'forgotten favourites',
    'from your favorites',
    'from your favourites',
  };

  static String? _referencedArtist(String normalizedTitle, String normalizedSub) {
    if (normalizedSub == 'similar to' ||
        normalizedSub == 'because you listened to' ||
        normalizedSub == 'more from' ||
        normalizedSub == 'fans of') {
      final a = MusicQualityFilter.primaryArtist(normalizedTitle).toLowerCase();
      return a.isEmpty ? null : a;
    }
    for (final prefix in const [
      'similar to ',
      'because you listened to ',
      'more from ',
      'fans of ',
    ]) {
      if (normalizedTitle.startsWith(prefix)) {
        final a = MusicQualityFilter.primaryArtist(
          normalizedTitle.substring(prefix.length),
        ).toLowerCase();
        return a.isEmpty ? null : a;
      }
    }
    return null;
  }

  /// Whether [item] fits the listener's taste on a non-personal Home shelf.
  bool matchesHomeItem(
    HomeItem item, {
    bool isNewRelease = false,
    Set<String> localIds = const {},
  }) {
    if (skipped.contains(item.id)) return false;
    final played = localIds.contains(item.id);
    if (!isCleanItem(item, played: played)) return false;

    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final track = homeItemToTrack(item);
      if (track == null) return false;
      return _matchesNonPersonalSong(track, isNewRelease: isNewRelease);
    }
    return _matchesCollection(item, isNewRelease: isNewRelease);
  }

  // ── Regional title & country detection ─────────────────────────────────

  static final List<_RegionalTagRule> _regionalTagRules = [
    _RegionalTagRule(
      RegExp(
          r'\b(bollywood|hindi|filmi|hindustani|ghazal|bhajan|devotional)\b',
          caseSensitive: false),
      languages: const {'hi'},
      countries: const {'IN'},
      scripts: const {'devanagari'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(punjabi|bhangra)\b', caseSensitive: false),
      languages: const {'pa'},
      countries: const {'IN'},
      scripts: const {'gurmukhi'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(tamil|kollywood|carnatic)\b', caseSensitive: false),
      languages: const {'ta'},
      countries: const {'IN'},
      scripts: const {'tamil'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(telugu|tollywood)\b', caseSensitive: false),
      languages: const {'te'},
      countries: const {'IN'},
      scripts: const {'telugu'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(kannada|sandalwood)\b', caseSensitive: false),
      languages: const {'kn'},
      countries: const {'IN'},
      scripts: const {'kannada'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(malayalam|mollywood)\b', caseSensitive: false),
      languages: const {'ml'},
      countries: const {'IN'},
      scripts: const {'malayalam'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(marathi)\b', caseSensitive: false),
      languages: const {'mr'},
      countries: const {'IN'},
      scripts: const {'devanagari'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(bengali|bangla)\b', caseSensitive: false),
      languages: const {'bn'},
      countries: const {'IN'},
      scripts: const {'bengali'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(gujarati)\b', caseSensitive: false),
      languages: const {'gu'},
      countries: const {'IN'},
      scripts: const {'gujarati'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(bhojpuri)\b', caseSensitive: false),
      languages: const {'bho'},
      countries: const {'IN'},
      scripts: const {'devanagari'},
    ),
    _RegionalTagRule(
      RegExp(r'\b(haryanvi)\b', caseSensitive: false),
      languages: const {'bgc'},
      countries: const {'IN'},
      scripts: const {'devanagari'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(india(?:'s|\u2019s)?|indian|desi|indipop|rajasthani|odia|assamese)\b",
          caseSensitive: false),
      languages: const {
        'hi', 'pa', 'ta', 'te', 'kn', 'ml', 'mr', 'bn', 'gu', 'bho', 'bgc',
        'or', 'as',
      },
      countries: const {'IN'},
      scripts: const {
        'devanagari', 'gurmukhi', 'tamil', 'telugu', 'kannada', 'malayalam',
        'bengali', 'gujarati', 'odia',
      },
    ),
    _RegionalTagRule(
      RegExp(r"\b(k-?pop|korean|korea(?:'s|\u2019s)?)\b", caseSensitive: false),
      languages: const {'ko'},
      countries: const {'KR'},
      scripts: const {'hangul'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(j-?pop|japanese|japan(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'ja'},
      countries: const {'JP'},
      scripts: const {'cjk'},
    ),
    _RegionalTagRule(
      RegExp(
          r"\b(cantopop|mandopop|chinese|china(?:'s|\u2019s)?|taiwan(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'zh'},
      countries: const {'CN', 'TW'},
      scripts: const {'cjk'},
    ),
    _RegionalTagRule(
      RegExp(
          r"\b(brazilian|sertanejo|pagode|brasil|brazil(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'pt'},
      countries: const {'BR'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(
          r"\b(reggaeton|corridos|bachata|mexican|mexico(?:'s|\u2019s)?|colombian|colombia(?:'s|\u2019s)?|argentin[ae]|spanish|spain(?:'s|\u2019s)?|españa)\b",
          caseSensitive: false),
      languages: const {'es'},
      countries: const {'MX', 'CO', 'AR', 'ES'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(arabic|khaleeji|egypt(?:'s|\u2019s)?|saudi)\b",
          caseSensitive: false),
      languages: const {'ar'},
      countries: const {'SA', 'EG'},
      scripts: const {'arabic'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(turkish|türk|turkey(?:'s|\u2019s)?|türkiye)\b",
          caseSensitive: false),
      languages: const {'tr'},
      countries: const {'TR'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(french|france(?:'s|\u2019s)?|français)\b",
          caseSensitive: false),
      languages: const {'fr'},
      countries: const {'FR'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(german|deutsch|germany(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'de'},
      countries: const {'DE'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(italian|italia|italy(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'it'},
      countries: const {'IT'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(russian|russia(?:'s|\u2019s)?)\b", caseSensitive: false),
      languages: const {'ru'},
      countries: const {'RU'},
      scripts: const {'cyrillic'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(thai|thailand(?:'s|\u2019s)?)\b", caseSensitive: false),
      languages: const {'th'},
      countries: const {'TH'},
      scripts: const {'thai'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(vietnamese|vietnam(?:'s|\u2019s)?)\b", caseSensitive: false),
      languages: const {'vi'},
      countries: const {'VN'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(indonesian|dangdut|indonesia(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'id'},
      countries: const {'ID'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(pinoy|opm|filipino|philippines(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {'tl', 'fil'},
      countries: const {'PH'},
      scripts: const {},
    ),
    _RegionalTagRule(
      RegExp(r"\b(pakistani|pakistan(?:'s|\u2019s)?|urdu)\b",
          caseSensitive: false),
      languages: const {'ur'},
      countries: const {'PK'},
      scripts: const {'arabic'},
    ),
    _RegionalTagRule(
      RegExp(r"\b(afrobeats?|amapiano|nigerian|nigeria(?:'s|\u2019s)?)\b",
          caseSensitive: false),
      languages: const {},
      countries: const {'NG', 'ZA'},
      scripts: const {},
    ),
  ];

  /// Infers a connection country passively from country-named shelves already
  /// in the Home response (e.g. "India's biggest hits" -> `IN`).
  static String? countryFromShelves(List<HomeSection> shelves) {
    final countryShelfHint = RegExp(
      r"\b(biggest\s+hits|top\s+hits|top\s+songs|trending|charts?|hotlist)\b",
      caseSensitive: false,
    );
    for (final s in shelves) {
      if (!countryShelfHint.hasMatch(s.title)) continue;
      for (final rule in _regionalTagRules) {
        if (rule.countries.length == 1 && rule.pattern.hasMatch(s.title)) {
          return rule.countries.first;
        }
      }
    }
    return null;
  }

  /// Whether [title] is allowed under the regional-title rule: titles naming a
  /// region/language/country (Bollywood, Hindi, Punjabi, Tamil, "India's ...")
  /// only pass when the listener chose that language/region/music.
  bool _allowsRegionalTitle(
    String title, {
    Set<String> credited = const {},
    List<HomeItem> shelfItems = const [],
  }) {
    final matched = [
      for (final rule in _regionalTagRules)
        if (rule.pattern.hasMatch(title)) rule,
    ];
    if (matched.isEmpty) return true;

    for (final rule in matched) {
      final langOk = rule.languages.any(preferredLanguages.contains);
      if (langOk) continue;
      final scriptOk =
          rule.scripts.isNotEmpty && rule.scripts.any(allowedScripts.contains);
      if (scriptOk) continue;
      final countryChartOk = wholeChart &&
          connectionCountry != null &&
          rule.countries.contains(connectionCountry!.toUpperCase());
      if (countryChartOk) continue;

      // Chosen-music override: at least half of credited artists (or shelf
      // items) are genuinely chosen artists (not 1-song stray plays!).
      if (credited.isNotEmpty) {
        final chosenCount = credited.where(chosenArtist).length;
        if (chosenCount > 0 && chosenCount * 2 >= credited.length) continue;
      }
      if (shelfItems.isNotEmpty) {
        final chosenItems = shelfItems.where((i) {
          final itemArtists = artistsOfItem(i);
          return itemArtists.isNotEmpty && itemArtists.any(chosenArtist);
        }).length;
        if (chosenItems > 0 && chosenItems * 2 >= shelfItems.length) continue;
      }

      return false;
    }
    return true;
  }

  bool _matchesNonPersonalSong(Track track, {required bool isNewRelease}) {
    if (!matchesTrack(track)) return false;

    final itemArtists = artistsOfTrack(track).toList();
    if (!_allowsRegionalTitle(track.trackName, credited: itemArtists.toSet())) {
      return false;
    }
    if (checkingRegion && hasTaste) {
      return itemArtists.any(playedArtist);
    }
    final rejectedCount = itemArtists.where(isRejectedRegionalArtist).length;
    final positiveCount = itemArtists
        .where((a) => playedArtist(a) || languageArtists.contains(a))
        .length;
    if (rejectedCount > 0 && rejectedCount >= positiveCount) {
      return false;
    }

    final isPlayed = itemArtists.any(playedArtist);
    final isLang = languageIds.contains(track.id) ||
        languageKeys.contains(MusicQualityFilter.songKey(track)) ||
        itemArtists.any(languageArtists.contains);
    final isTrustedChart = itemArtists.any(trustedChartArtists.contains);

    if (isPlayed || isLang) return true;
    // For multi-artist tracks (e.g. regional collab with 1 global guest),
    // require at least half of credited artists to be chosen/trusted.
    if (isTrustedChart) {
      if (itemArtists.length <= 1) return true;
      final trustedCount = itemArtists
          .where((a) =>
              playedArtist(a) ||
              languageArtists.contains(a) ||
              trustedChartArtists.contains(a))
          .length;
      if (trustedCount * 2 >= itemArtists.length) return true;
    }

    // Script guard for items not explicitly chosen or on a matching chart.
    final nonLatin =
        detectNonLatinScripts('${track.trackName} ${track.artistName}');
    if (nonLatin.isNotEmpty) {
      return nonLatin.every(allowedScripts.contains);
    }

    // One-language market where listener plays local music, or signed-out cold
    // guest: normal official music of the market is welcome.
    if (wholeChart) return true;
    if (!hasTaste && !signedIn) {
      if (foreignOrMultiMarket &&
          (checkingRegion ||
              trustedChartArtists.isNotEmpty ||
              languageArtists.isNotEmpty)) {
        // Multi-language, foreign or unknown connection: a cold guest waits
        // for the charts, then sees well-known music, not random uploads.
        return isTrustedChart || isLang;
      }
      return true;
    }

    // In a multi-language market (like India) or when connected from a country
    // outside the phone's locale, an unrecognized artist not on played,
    // language, or global/outside charts is likely a regional upload.
    if (foreignOrMultiMarket) {
      return false;
    }

    // One-language market with taste (e.g. US listener in US): allow clean
    // official releases/songs not on a rejected regional list, matching scripts.
    return !isNewRelease || track.artistChannel == true || track.albumId != null;
  }

  bool _matchesCollection(HomeItem item, {required bool isNewRelease}) {
    final credited = <String>{...artistsOfItem(item)};
    _addTitleArtistMatches(item.title.toLowerCase(), credited);

    // Regional title check applies to every non-personal album, playlist, mix.
    if (!_allowsRegionalTitle(item.title, credited: credited)) {
      return false;
    }

    // 1. Judge by already-loaded tracks if available (zero network requests).
    final loaded = _loadedTracksFor(item);
    if (loaded != null && loaded.isNotEmpty) {
      final clean = loaded.where((t) => isCleanSong(t)).toList();
      if (clean.isEmpty) return false;
      final fitting = clean
          .where((t) =>
              matchesTrack(t) &&
              !artistsOfTrack(t).every(isRejectedRegionalArtist))
          .toList();
      if (fitting.length * 2 < clean.length) return false;
      if (checkingRegion && hasTaste) {
        return fitting.any((t) => artistsOfTrack(t).any(playedArtist));
      }
      if (hasTaste && foreignOrMultiMarket && !playsLocal) {
        final matchingCount = fitting
            .where((t) => artistsOfTrack(t).any((a) =>
                playedArtist(a) ||
                languageArtists.contains(a) ||
                trustedChartArtists.contains(a)))
            .length;
        return matchingCount * 2 >= clean.length;
      }
      return true;
    }

    // 2. Judge by artist credits & explicit title mentions (never guess).
    if (credited.isEmpty) {
      return false;
    }

    final rejectedCount = credited.where(isRejectedRegionalArtist).length;
    final positiveCount = credited
        .where((a) => playedArtist(a) || languageArtists.contains(a))
        .length;
    if (rejectedCount > 0 && rejectedCount >= positiveCount) {
      return false;
    }

    if (checkingRegion && hasTaste) {
      final playedCount = credited.where(playedArtist).length;
      return playedCount > 0 && playedCount * 2 >= credited.length;
    }

    final fittingCount = credited
        .where((a) =>
            playedArtist(a) ||
            languageArtists.contains(a) ||
            trustedChartArtists.contains(a))
        .length;

    // A playlist/mix (or any multi-artist collection) passes ONLY when at
    // least half of its credited artists are chosen or on a trusted chart.
    if (item.contentType == HomeContentType.playlist || credited.length >= 2) {
      if (fittingCount > 0 && fittingCount * 2 >= credited.length) {
        return true;
      }
      if (item.contentType != HomeContentType.playlist &&
          (wholeChart ||
              (!foreignOrMultiMarket && !hasTaste && !signedIn)) &&
          matchesAllowedScripts('${item.title} ${item.subtitle}')) {
        return true;
      }
      return false;
    }

    if (fittingCount > 0) return true;

    if (!matchesAllowedScripts('${item.title} ${item.subtitle}')) {
      return false;
    }

    // One-language market normal music (when playing local or cold guest).
    if (wholeChart || (!foreignOrMultiMarket && !hasTaste && !signedIn)) {
      return true;
    }

    // Otherwise not enough evidence: prefer leaving out over guessing.
    return false;
  }

  List<Track>? _loadedTracksFor(HomeItem item) {
    if (knownCollectionTracks.isEmpty) return null;
    final candidates = <String>[
      item.id,
      if (item.browseId != null) item.browseId!,
      item.id.replaceFirst(RegExp('^VL'), ''),
      if (item.browseId != null)
        item.browseId!.replaceFirst(RegExp('^VL'), ''),
    ];
    for (final key in candidates) {
      final list = knownCollectionTracks[key];
      if (list != null && list.isNotEmpty) return list;
    }
    return null;
  }

  static final List<RegExp> _explicitArtistTitleForms = [
    RegExp(r'^(.+?)\s+(?:super|replay\s+|archive\s+|discover\s+)?mix(?:es)?$'),
    RegExp(r'^mix\s*[-:]\s*(.+)$'),
    RegExp(r'^(.+?)\s+radio$'),
    RegExp(r'^radio\s*[-:]\s*(.+)$'),
    RegExp(r'^this\s+is\s+(.+)$'),
    RegExp(r'^(?:the\s+)?best\s+of\s+(.+)$'),
    RegExp(r'^(.+?)\s+essentials$'),
  ];
  static final RegExp _andMoreTitleForm =
      RegExp(r'^(.+?)\s+(?:&|and)\s+more$');

  /// Single common English / genre / mood words that must come from an
  /// explicit artist credit rather than a collection title alone (e.g. playing
  /// "Future" must never admit "Future Bass" or an uncredited "Future Mix").
  static const Set<String> _commonSingleWords = {
    'future', 'chill', 'focus', 'workout', 'party', 'romance', 'love', 'sad',
    'sleep', 'feel', 'good', 'happy', 'pop', 'rock', 'jazz', 'blues', 'soul',
    'funk', 'indie', 'metal', 'folk', 'latin', 'country', 'reggae', 'classic',
    'classical', 'dance', 'house', 'trap', 'bass', 'beat', 'beats', 'vibe',
    'vibes', 'mood', 'moods', 'night', 'morning', 'summer', 'winter', 'rain',
    'sun', 'fire', 'air', 'water', 'ice', 'live', 'free', 'pure', 'deep',
    'soft', 'dark', 'light', 'gold', 'blue', 'pink', 'red', 'black', 'white',
    'new', 'old', 'time', 'life', 'home', 'world', 'dream', 'heart', 'mind',
    'music', 'sound', 'noise', 'wave', 'flow', 'drive', 'road', 'energy',
    'relax', 'calm', 'study', 'coffee', 'acoustic', 'electronic', 'ambient',
    'retro', 'vintage', 'modern', 'fresh', 'hot', 'cool', 'sweet', 'wild',
    'young', 'kids', 'family', 'holiday', 'christmas', 'wedding', 'gym',
    'run', 'running', 'gaming', 'commute', 'best', 'top', 'hit', 'hits',
    'song', 'songs', 'star', 'real', 'super', 'ultra', 'mega', 'club',
  };

  void _addTitleArtistMatches(String lowerTitle, Set<String> out) {
    final trimmed = lowerTitle.trim();
    if (trimmed.isEmpty) return;
    final pool = <String>{
      ...artists,
      ...likedArtists,
      ...languageArtists,
      ...trustedChartArtists,
      ...localArtists,
    };

    void tryCandidate(String raw) {
      final cand = MusicQualityFilter.primaryArtist(raw).toLowerCase().trim();
      if (cand.length < 3) return;
      // Single common words require an explicit artist credit.
      if (!cand.contains(' ') && _commonSingleWords.contains(cand)) return;
      if (pool.contains(cand)) {
        out.add(cand);
      }
    }

    final moreMatch = _andMoreTitleForm.firstMatch(trimmed);
    if (moreMatch != null) {
      for (final part in splitArtists(moreMatch.group(1)!)) {
        tryCandidate(part);
      }
      return;
    }

    for (final pattern in _explicitArtistTitleForms) {
      final m = pattern.firstMatch(trimmed);
      if (m != null) {
        tryCandidate(m.group(1)!);
        return;
      }
    }
  }

  /// Whether [item] credits an artist the listener plays.
  bool isByPlayedArtist(HomeItem item) {
    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final t = homeItemToTrack(item);
      return t != null && artistsOfTrack(t).any(playedArtist);
    }
    final credited = <String>{...artistsOfItem(item)};
    _addTitleArtistMatches(item.title.toLowerCase(), credited);
    return credited.any(playedArtist);
  }

  bool isByLanguageArtist(HomeItem item) {
    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final t = homeItemToTrack(item);
      if (t == null) return false;
      return languageIds.contains(t.id) ||
          languageKeys.contains(MusicQualityFilter.songKey(t)) ||
          artistsOfTrack(t).any(languageArtists.contains);
    }
    final credited = <String>{...artistsOfItem(item)};
    _addTitleArtistMatches(item.title.toLowerCase(), credited);
    return credited.any(languageArtists.contains);
  }

  bool isByTrustedChartArtist(HomeItem item) {
    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final t = homeItemToTrack(item);
      return t != null && artistsOfTrack(t).any(trustedChartArtists.contains);
    }
    final credited = <String>{...artistsOfItem(item)};
    _addTitleArtistMatches(item.title.toLowerCase(), credited);
    return credited.any(trustedChartArtists.contains);
  }

  // ── Script detection (guard against unchosen regional-script uploads) ────

  static Set<String> detectNonLatinScripts(String text) {
    final scripts = <String>{};
    for (final rune in text.runes) {
      final s = _scriptOfRune(rune);
      if (s != null) scripts.add(s);
    }
    return scripts;
  }

  static String? _scriptOfRune(int r) {
    if (r >= 0x0900 && r <= 0x097F) return 'devanagari';
    if (r >= 0x0980 && r <= 0x09FF) return 'bengali';
    if (r >= 0x0A00 && r <= 0x0A7F) return 'gurmukhi';
    if (r >= 0x0A80 && r <= 0x0AFF) return 'gujarati';
    if (r >= 0x0B00 && r <= 0x0B7F) return 'odia';
    if (r >= 0x0B80 && r <= 0x0BFF) return 'tamil';
    if (r >= 0x0C00 && r <= 0x0C7F) return 'telugu';
    if (r >= 0x0C80 && r <= 0x0CFF) return 'kannada';
    if (r >= 0x0D00 && r <= 0x0D7F) return 'malayalam';
    if (r >= 0x0D80 && r <= 0x0DFF) return 'sinhala';
    if (r >= 0x0E00 && r <= 0x0E7F) return 'thai';
    if (r >= 0x0600 && r <= 0x06FF) return 'arabic';
    if (r >= 0x0590 && r <= 0x05FF) return 'hebrew';
    if (r >= 0x0400 && r <= 0x04FF) return 'cyrillic';
    if (r >= 0x0370 && r <= 0x03FF) return 'greek';
    if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) {
      return 'hangul';
    }
    if ((r >= 0x3040 && r <= 0x30FF) || (r >= 0x4E00 && r <= 0x9FFF)) {
      return 'cjk';
    }
    return null;
  }

  static Set<String> _scriptsForLanguage(String lang) => switch (lang) {
        'hi' || 'mr' || 'ne' || 'bho' || 'bgc' || 'sa' => const {'devanagari'},
        'bn' || 'as' => const {'bengali'},
        'pa' => const {'gurmukhi', 'devanagari'},
        'gu' => const {'gujarati'},
        'or' => const {'odia'},
        'ta' => const {'tamil'},
        'te' => const {'telugu'},
        'kn' => const {'kannada'},
        'ml' => const {'malayalam'},
        'si' => const {'sinhala'},
        'th' => const {'thai'},
        'ar' || 'ur' || 'fa' => const {'arabic'},
        'he' || 'iw' => const {'hebrew'},
        'ru' || 'uk' || 'bg' || 'sr' => const {'cyrillic'},
        'el' => const {'greek'},
        'ko' => const {'hangul'},
        'ja' || 'zh' => const {'cjk'},
        _ => const {},
      };

  Set<String> _computeAllowedScripts({
    required Set<String> preferredLanguages,
    required List<Track> familiar,
    required List<Track> langTracks,
    required List<Track> localCharts,
  }) {
    final allowed = <String>{};
    for (final lang in preferredLanguages) {
      allowed.addAll(_scriptsForLanguage(lang.toLowerCase()));
    }
    for (final t in langTracks) {
      allowed.addAll(detectNonLatinScripts('${t.trackName} ${t.artistName}'));
    }
    // Only unlock a script from listening history when the artist is chosen
    // (one stray play of a regional script does not unlock that script).
    for (final t in familiar) {
      if (chosenTrack(t)) {
        allowed.addAll(detectNonLatinScripts('${t.trackName} ${t.artistName}'));
      }
    }
    if (wholeChart) {
      for (final t in localCharts) {
        allowed.addAll(detectNonLatinScripts('${t.trackName} ${t.artistName}'));
      }
    }
    return allowed;
  }

  bool matchesAllowedScripts(String text) {
    final found = detectNonLatinScripts(text);
    if (found.isEmpty) return true;
    return found.every(allowedScripts.contains);
  }

  /// Build a [HomeItem] from a [Track], preserving full metadata.
  static HomeItem itemFromTrack(Track t) {
    final isAlbum = t.id.startsWith('MPREb') || t.id.startsWith('OLAK');
    final isPlaylist = t.id.startsWith('VL') || t.id.startsWith('PL');
    final isArtist = t.id.startsWith('UC');
    final isSong = !isAlbum && !isPlaylist && !isArtist && t.id.length == 11;
    final artists =
        t.artistName.isEmpty ? const <String>[] : [t.artistName];
    return HomeItem(
      id: t.id,
      videoId: isSong ? t.id : null,
      browseId: isSong ? null : t.id,
      title: t.trackName,
      subtitle: t.artistName,
      artworkUrl: t.albumArtUrl,
      contentType: isAlbum
          ? HomeContentType.album
          : isPlaylist
              ? HomeContentType.playlist
              : isArtist
                  ? HomeContentType.artist
                  : HomeContentType.song,
      artists: artists,
      supportLevel: t.albumArtUrl.isEmpty
          ? SupportLevel.partiallySupported
          : SupportLevel.fullySupported,
      playability: isSong ? Playability.playable : Playability.unknown,
      videoType: t.videoType,
      artistChannel: t.artistChannel,
      durationMs: t.durationMs,
      albumId: t.albumId,
    );
  }

  /// Converts a [HomeItem] (song, album, or playlist) into a [Track] shell for
  /// `MusicProvider.newReleases` consumers.
  static Track trackFromItem(HomeItem item) {
    final existing = homeItemToTrack(item);
    if (existing != null) return existing;
    return Track(
      id: item.id,
      trackName: item.title,
      artistName:
          item.artists.isNotEmpty ? item.artists.join(', ') : item.subtitle,
      albumName: '',
      previewUrl: '',
      albumArt: item.artworkUrl,
      source: 'youtube',
      videoType: item.videoType,
      artistChannel: item.artistChannel,
      durationMs: item.durationMs,
      albumId: item.albumId,
    );
  }

  static final RegExp _notWordChars = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  /// Normalized title+artist keys used to dedupe the same song even when one
  /// card is a single/album and another is a song, when punctuation differs
  /// ("Sachin-Jigar" vs "Sachin Jigar"), when packaging differs ("Tu Mil Jaaye"
  /// vs "Tu Mil Jaaye (From \"KING\")"), or when credited artists are reordered.
  static Set<String> itemSongKeys(HomeItem item) {
    final keys = <String>{};
    final t = homeItemToTrack(item);
    if (t != null) {
      final k = MusicQualityFilter.songKey(t);
      if (k.isNotEmpty) keys.add(k);
    }
    final cleanTitle = MusicQualityFilter.cleanTitle(item.title)
        .toLowerCase()
        .replaceAll(_notWordChars, ' ')
        .trim();
    if (cleanTitle.isEmpty) return keys;
    for (final rawArtist in artistsOfItem(item)) {
      final normArtist =
          rawArtist.toLowerCase().replaceAll(_notWordChars, ' ').trim();
      if (normArtist.isEmpty) continue;
      keys.add('$cleanTitle|$normArtist');
    }
    return keys;
  }

  /// Primary key used to prevent duplicate songs across or within rows.
  static String? itemSongKey(HomeItem item) => itemSongKeys(item).firstOrNull;

  static Iterable<T> dailyRotate<T>(List<T> items, int day) sync* {
    if (items.isEmpty) return;
    final offset = day % items.length;
    yield* items.skip(offset);
    yield* items.take(offset);
  }

  /// Whether the UTC calendar date for [day] (days since epoch) is in December.
  static bool isDecember(int day) =>
      DateTime.fromMillisecondsSinceEpoch(
        day * Duration.millisecondsPerDay,
        isUtc: true,
      ).month ==
      DateTime.december;

  static final RegExp _christmasTitle = RegExp(
    r'\b('
    r'christmas|x-?mas|merry\s+x-?mas|feliz\s+navidad|'
    r'jingle\s+bells?|jingle\s+bell\s+rock|silent\s+night|'
    r'santa\s+(?:claus|baby|tell\s+me)|mistletoe|sleigh\s+ride|'
    r'winter\s+wonderland|deck\s+the\s+halls|frosty\s+the\s+snowman|'
    r'rudolph|o\s+holy\s+night|let\s+it\s+snow|'
    r'little\s+drummer\s+boy|silver\s+bells|holly\s+jolly|'
    r'hark\s+the\s+herald|o\s+come\s+all\s+ye\s+faithful|'
    r'we\s+wish\s+you\s+a\s+merry|carol\s+of\s+the\s+bells|'
    r"rockin'?\s+around\s+the\s+christmas"
    r')\b',
    caseSensitive: false,
  );

  /// Whether [title] is a seasonal Christmas song.
  static bool isChristmasTitle(String title) =>
      _christmasTitle.hasMatch(title);

  // ── New releases & every Home row filtering ──────────────────────────────

  /// Selects taste-first New releases from actual release sources only
  /// (never old global/regional Top 100 chart hits):
  /// - Played artists first, then language chart artists, then other fitting
  ///   current releases.
  List<HomeItem> selectNewReleases({
    required int day,
    List<HomeItem> nativeItems = const [],
    List<Track> rawNewReleases = const [],
    List<HomeItem> extraItems = const [],
    Set<String> localIds = const {},
    int limit = kMaxHomeRowItems,
  }) {
    final allowChristmas = isDecember(day);
    final candidates = <HomeItem>[
      ...nativeItems,
      for (final t in rawNewReleases) itemFromTrack(t),
      ...extraItems,
    ];

    final playedTier = <HomeItem>[];
    final langTier = <HomeItem>[];
    final globalTier = <HomeItem>[];

    for (final item in candidates) {
      if (!allowChristmas && isChristmasTitle(item.title)) continue;
      if (!matchesHomeItem(item, isNewRelease: true, localIds: localIds)) {
        continue;
      }
      if (isByPlayedArtist(item)) {
        playedTier.add(item);
      } else if (isByLanguageArtist(item)) {
        langTier.add(item);
      } else {
        globalTier.add(item);
      }
    }

    final rotate = hasTaste;
    Iterable<HomeItem> order(List<HomeItem> list) =>
        rotate ? dailyRotate(list, day) : list;

    final ordered = <HomeItem>[
      ...order(playedTier),
      ...order(langTier),
      ...order(globalTier),
    ];

    final out = <HomeItem>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};
    final artistCounts = <String, int>{};

    for (final item in ordered) {
      if (out.length >= limit) break;
      if (!_admitItem(
        item,
        seenIds: seenIds,
        seenKeys: seenKeys,
        artistCounts: artistCounts,
        maxPerArtist: 2,
      )) {
        continue;
      }
      out.add(item);
    }

    return out;
  }

  /// Filters every Home row according to the shared taste rules:
  /// - Strips chart/Trending rows (Trending has its own dedicated shelf).
  /// - Replaces Quick picks with the ranked [quick] tracks (>= 4 floor).
  /// - Keeps genuine account-own shelves (Listen again, personal mixes, From
  ///   your library, Similar to played artist), dropping only spam/non-music.
  /// - Filters New releases, Song mixes, and every other shelf by taste.
  /// - Refills short rows ONLY with matching content kind (releases in New
  ///   releases, mixes in mixes, albums in albums, songs in songs), else drops.
  /// - When signed in and strict rules leave fewer than 3 rows, admits clean
  ///   non-spam, non-rejected-regional shelves from the account's own feed.
  /// - Enforces >= 4 minimum and no neighbour repeats (including the final row
  ///   against visible Trending songs) in the final display order.
  List<HomeSection> filterSections({
    required List<HomeSection> shelves,
    required int day,
    required List<Track> quick,
    required List<HomeItem> filteredNewReleases,
    List<Track> accountSongs = const [],
    List<Track> relatedSongs = const [],
    List<Track> mixSongs = const [],
    Set<String> localIds = const {},
    List<Track> trending = const [],
    Set<String> pagedSectionIds = const {},
  }) {
    final allowChristmas = isDecember(day);

    // Type-matched refill pools (played artists first).
    final playedNewReleases =
        filteredNewReleases.where(isByPlayedArtist).toList();
    final playedTracks = <HomeItem>[
      for (final t in [
        ...accountSongs,
        ...relatedSongs,
        ...mixSongs,
        ...outside.current,
        ...global,
        ...regional.languages.expand((l) => l),
        ..._familiar,
      ])
        if (!skipped.contains(t.id) &&
            (allowChristmas || !isChristmasTitle(t.trackName)) &&
            isCleanSong(t, played: localIds.contains(t.id)) &&
            matchesTrack(t) &&
            artistsOfTrack(t).any(playedArtist))
          itemFromTrack(t),
    ];

    final playedRefillSongs = <HomeItem>[
      ...dailyRotate(
          playedNewReleases
              .where((i) => i.contentType == HomeContentType.song)
              .toList(),
          day),
      ...dailyRotate(
          playedTracks
              .where((i) => i.contentType == HomeContentType.song)
              .toList(),
          day),
    ];
    final refillReleases = <HomeItem>[
      ...dailyRotate(playedNewReleases, day),
      ...dailyRotate(filteredNewReleases, day),
    ];

    // Same-type collection pools harvested from clean fitting items across the
    // feed so a short mixes/albums shelf only refills with mixes/albums.
    final playedMixes = <HomeItem>[];
    final otherMixes = <HomeItem>[];
    final playedAlbums = <HomeItem>[
      ...playedNewReleases
          .where((i) => i.contentType == HomeContentType.album),
    ];
    final otherAlbums = <HomeItem>[
      ...filteredNewReleases
          .where((i) => i.contentType == HomeContentType.album),
    ];
    for (final s in shelves) {
      if (isHomeChartShelf(s)) continue;
      for (final item in s.items) {
        if (!matchesHomeItem(item, localIds: localIds)) continue;
        if (item.contentType == HomeContentType.playlist) {
          if (isByPlayedArtist(item)) {
            playedMixes.add(item);
          } else {
            otherMixes.add(item);
          }
        } else if (item.contentType == HomeContentType.album) {
          if (isByPlayedArtist(item)) {
            playedAlbums.add(item);
          } else {
            otherAlbums.add(item);
          }
        }
      }
    }
    final refillMixes = <HomeItem>[
      ...dailyRotate(playedMixes, day),
      ...dailyRotate(otherMixes, day),
    ];
    final refillAlbums = <HomeItem>[
      ...dailyRotate(playedAlbums, day),
      ...dailyRotate(otherAlbums, day),
    ];

    final videoCandidates = <Track>[
      for (final t in [
        ...accountSongs,
        ...relatedSongs,
        ...mixSongs,
        ...outside.current,
        ...regional.languages.expand((l) => l),
        ...global,
        ...outside.preferred,
        ...regional.videos,
        ..._familiar,
      ])
        if (t.videoType == MusicQualityFilter.omv &&
            t.artistChannel != false &&
            !skipped.contains(t.id) &&
            (allowChristmas || !isChristmasTitle(t.trackName)) &&
            isCleanSong(t) &&
            matchesTrack(t) &&
            !artistsOfTrack(t).every(isRejectedRegionalArtist))
          t,
    ];
    final playedVids = videoCandidates
        .where((t) => artistsOfTrack(t).any(playedArtist))
        .toList();
    final otherVids = videoCandidates
        .where((t) => !artistsOfTrack(t).any(playedArtist))
        .toList();
    final orderedVids = [
      ...(hasTaste ? dailyRotate(playedVids, day) : playedVids),
      ...(hasTaste ? dailyRotate(otherVids, day) : otherVids),
    ];
    final refillVideos = <HomeItem>[
      for (final t in orderedVids) _videoItemFromTrack(t),
    ];

    List<HomeItem> refillPoolFor(HomeSection shelf) {
      if (isNewReleasesShelf(shelf)) return refillReleases;
      final name = SectionIdentity.normalizedTitle(shelf.title);
      final dominant = shelf.dominantType;
      if (dominant == HomeContentType.playlist ||
          name.contains('mix') ||
          name.contains('playlist')) {
        return refillMixes;
      }
      if (dominant == HomeContentType.album || name.contains('album')) {
        return refillAlbums;
      }
      if (dominant == HomeContentType.video ||
          shelf.presentation == HomePresentation.videoRail ||
          SectionIdentity.semanticSlug(shelf) == 'videos') {
        return refillVideos;
      }
      final songCount = shelf.items
          .where((i) => i.contentType == HomeContentType.song)
          .length;
      if (shelf.items.isNotEmpty && songCount * 2 >= shelf.items.length) {
        return playedRefillSongs;
      }
      return const [];
    }

    final result = <HomeSection>[];
    final seenTitles = <String>{};
    var prevIds = <String>{};
    var prevKeys = <String>{};

    for (final shelf in shelves) {
      if (isHomeChartShelf(shelf)) continue;
      if (!seenTitles.add(SectionIdentity.normalizedTitle(shelf.title))) {
        continue;
      }

      // Quick picks: already selected by HomePickSources, deduped against
      // immediately preceding row and strictly held to the >= 4 floor.
      if (shelfRoleOf(shelf) == HomeShelfRole.quickPicks) {
        final items = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        for (final t in quick) {
          final item = itemFromTrack(t);
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(item,
              seenIds: seenIds, seenKeys: seenKeys, maxPerArtist: 2)) {
            continue;
          }
          items.add(item);
        }
        if (items.length < kMinHomeRowItems && items.isNotEmpty) {
          _refillFrom(
            target: items,
            pool: playedRefillSongs,
            prevIds: prevIds,
            prevKeys: prevKeys,
            seenIds: seenIds,
            seenKeys: seenKeys,
            maxPerArtist: 2,
            allowChristmas: allowChristmas,
          );
        }
        if (items.length >= kMinHomeRowItems) {
          final section = _copySection(shelf, items);
          result.add(section);
          (prevIds, prevKeys) = _neighbourKeys(items);
        }
        continue;
      }

      // New releases shelf: played artists first, then current fitting releases
      // only (never old global/regional hits).
      if (isNewReleasesShelf(shelf)) {
        final combined = selectNewReleases(
          day: day,
          nativeItems: shelf.items,
          extraItems: filteredNewReleases,
          localIds: localIds,
          limit: kMaxHomeRowItems * 2,
        );
        final items = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in combined) {
          if (items.length >= kMaxHomeRowItems) break;
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(item,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: artistCounts,
              maxPerArtist: 2)) {
            continue;
          }
          items.add(item);
        }
        if (items.length < kMinHomeRowItems) {
          _refillFrom(
            target: items,
            pool: refillReleases,
            prevIds: prevIds,
            prevKeys: prevKeys,
            seenIds: seenIds,
            seenKeys: seenKeys,
            artistCounts: artistCounts,
            maxPerArtist: 2,
            allowChristmas: allowChristmas,
          );
        }
        if (items.length >= kMinHomeRowItems) {
          final section = _copySection(shelf, items);
          result.add(section);
          (prevIds, prevKeys) = _neighbourKeys(items);
        }
        continue;
      }

      final personal = isPersonalShelf(shelf);

      // Non-personal shelf with an unchosen regional title (e.g.
      // "India's biggest hits", "Bollywood ...") is dropped outright.
      if (!personal &&
          !_allowsRegionalTitle(shelf.title, shelfItems: shelf.items)) {
        continue;
      }

      final originalCount = shelf.items.length;
      final kept = <HomeItem>[];
      final seenIds = <String>{};
      final seenKeys = <String>{};
      final artistCounts = <String, int>{};

      for (final item in shelf.items) {
        if (kept.length >= kMaxHomeRowItems) break;
        if (skipped.contains(item.id)) continue;
        if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;

        final ok = personal
            ? isCleanItem(
                item,
                played: localIds.contains(item.id),
                personalShelf: true,
              )
            : matchesHomeItem(item, localIds: localIds);
        if (!ok) continue;

        if (!_admitItem(
          item,
          seenIds: seenIds,
          seenKeys: seenKeys,
          artistCounts: personal ? null : artistCounts,
          maxPerArtist: personal ? null : 2,
        )) {
          continue;
        }
        kept.add(item);
      }

      // A non-personal row of which fewer than half of the original items
      // survive is dropped outright — never refilled under its old title.
      if (!personal && kept.length * 2 < originalCount) {
        continue;
      }

      // Never leave a row with fewer than 4 items: refill ONLY with matching
      // content kind (songs in songs, mixes in mixes, albums in albums), else
      // drop the row.
      if (kept.length < kMinHomeRowItems && (kept.isNotEmpty || personal)) {
        final pool = refillPoolFor(shelf);
        if (pool.isNotEmpty) {
          _refillFrom(
            target: kept,
            pool: pool,
            prevIds: prevIds,
            prevKeys: prevKeys,
            seenIds: seenIds,
            seenKeys: seenKeys,
            artistCounts: personal ? null : artistCounts,
            maxPerArtist: personal ? null : 2,
            allowChristmas: allowChristmas,
          );
        }
      }

      if (kept.length >= kMinHomeRowItems) {
        final section = _copySection(shelf, kept);
        result.add(section);
        (prevIds, prevKeys) = _neighbourKeys(kept);
      }
    }

    // Curated Home categories not always sent by FEmusic_home (at most 3 new
    // rows: New releases when omitted, From your likes rediscovery, and
    // official Music videos 16:9). Each goes through the exact same taste,
    // spam, 4-item floor, and neighbour-dedupe rules.
    if (shelves.isNotEmpty) {
      // 1. New releases (guaranteed when omitted by native Home and >= 4 real
      // releases exist).
      if (!result.any(isNewReleasesShelf) &&
          filteredNewReleases.length >= kMinHomeRowItems) {
        final items = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in filteredNewReleases) {
          if (items.length >= kMaxHomeRowItems) break;
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(item,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: artistCounts,
              maxPerArtist: 2)) {
            continue;
          }
          items.add(item);
        }
        if (items.length >= kMinHomeRowItems) {
          result.add(HomeSection(
            id: 'curated_new_releases:album',
            title: 'New releases',
            items: items,
            presentation: HomePresentation.grid,
            provenance: 'new_release',
          ));
          (prevIds, prevKeys) = _neighbourKeys(items);
        }
      }

      // 2. Music videos (16:9 official music videos only, taste-filtered;
      // sits before From your likes so it does not crowd Trending).
      final hasVideoShelf = result.any((s) =>
          SectionIdentity.semanticSlug(s) == 'videos' ||
          s.presentation == HomePresentation.videoRail);
      if (!hasVideoShelf && refillVideos.length >= kMinHomeRowItems) {
        final items = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in refillVideos) {
          if (items.length >= kMaxHomeRowItems) break;
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(item,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: artistCounts,
              maxPerArtist: 2)) {
            continue;
          }
          items.add(item);
        }
        if (items.length >= kMinHomeRowItems) {
          result.add(HomeSection(
            id: 'curated_music_videos:video',
            title: 'Music videos',
            items: items,
            presentation: HomePresentation.videoRail,
            provenance: 'curated_videos',
          ));
          (prevIds, prevKeys) = _neighbourKeys(items);
        }
      }

      // 3. From your likes (rediscover clean liked songs; sits after Music
      // videos so chart-derived videos stay clear of Trending).
      final hasLibraryShelf = result.any((s) {
        final n = SectionIdentity.normalizedTitle(s.title);
        return _libraryTitles.contains(n) ||
            (s.headerBrowseId != null &&
                (_personalHeaderBrowseIds.contains(s.headerBrowseId) ||
                    s.headerBrowseId!.startsWith('FEmusic_library_')));
      });
      if (!hasLibraryShelf && _likes.length >= kMinHomeRowItems) {
        final quickIds = quick.map((t) => t.id).toSet();
        final recentIds = {
          for (final s in result)
            if (shelfRoleOf(s) == HomeShelfRole.history)
              ...s.items.take(8).map((i) => i.id),
        };
        final cleanAll = _likes
            .where((t) =>
                !skipped.contains(t.id) &&
                !recentIds.contains(t.id) &&
                isCleanSong(t, played: true))
            .toList();
        final withoutQuick =
            cleanAll.where((t) => !quickIds.contains(t.id)).toList();
        final pool =
            withoutQuick.length >= kMinHomeRowItems ? withoutQuick : cleanAll;
        final items = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final t in dailyRotate(pool, day)) {
          if (items.length >= kMaxHomeRowItems) break;
          final item = itemFromTrack(t);
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(item,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: artistCounts,
              maxPerArtist: 2)) {
            continue;
          }
          items.add(item);
        }
        if (items.length >= kMinHomeRowItems) {
          result.add(HomeSection(
            id: 'curated_from_your_likes:song',
            title: 'From your likes',
            items: items,
            presentation: HomePresentation.artworkRail,
            provenance: 'local_likes',
          ));
          (prevIds, prevKeys) = _neighbourKeys(items);
        }
      }
    }

    // Signed-in account fallback: when strict rules leave fewer than 3 rows
    // (e.g. brand-new account or failed/slow charts), admit clean non-spam,
    // non-rejected-regional shelves from the account's own feed.
    if (signedIn && result.length < 3) {
      final includedTitles = {
        for (final s in result) SectionIdentity.normalizedTitle(s.title),
      };
      for (final shelf in shelves) {
        if (result.length >= 3) break;
        if (isHomeChartShelf(shelf) ||
            shelfRoleOf(shelf) == HomeShelfRole.quickPicks) {
          continue;
        }
        final norm = SectionIdentity.normalizedTitle(shelf.title);
        if (!includedTitles.add(norm)) continue;
        if (!_allowsRegionalTitle(shelf.title, shelfItems: shelf.items)) {
          continue;
        }

        final kept = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in shelf.items) {
          if (kept.length >= kMaxHomeRowItems) break;
          if (!_isCleanAccountFallbackItem(item, localIds: localIds)) continue;
          if (!_admitItem(
            item,
            seenIds: seenIds,
            seenKeys: seenKeys,
            artistCounts: artistCounts,
            maxPerArtist: 2,
          )) {
            continue;
          }
          kept.add(item);
        }
        if (kept.length >= kMinHomeRowItems &&
            kept.length * 2 >= shelf.items.length) {
          result.add(_copySection(shelf, kept));
        }
      }
    }

    // Apply >= 4 minimum and neighbour-repeat rules in the FINAL display order:
    // first-page rows -> visible Trending (top 5) -> paged rows.
    return _enforceDisplayOrderRules(
      sections: result,
      trending: trending,
      pagedSectionIds: pagedSectionIds,
      refillPoolFor: refillPoolFor,
      allowChristmas: allowChristmas,
    );
  }

  bool _isCleanAccountFallbackItem(
    HomeItem item, {
    Set<String> localIds = const {},
  }) {
    if (skipped.contains(item.id)) return false;
    final played = localIds.contains(item.id);
    if (!isCleanItem(item, played: played, personalShelf: true)) return false;
    if (!_allowsRegionalTitle(item.title,
        credited: artistsOfItem(item).toSet())) {
      return false;
    }

    if (item.contentType == HomeContentType.song ||
        item.contentType == HomeContentType.video) {
      final t = homeItemToTrack(item);
      if (t == null) return false;
      if (!matchesTrack(t)) return false;
      final itemArtists = artistsOfTrack(t).toList();
      if (itemArtists.isNotEmpty &&
          itemArtists.every(isRejectedRegionalArtist)) {
        return false;
      }
      final trusted = itemArtists
          .any((a) => playedArtist(a) || languageArtists.contains(a));
      if (!trusted && !matchesAllowedScripts('${t.trackName} ${t.artistName}')) {
        return false;
      }
      return true;
    }

    final loaded = _loadedTracksFor(item);
    if (loaded != null && loaded.isNotEmpty) {
      final clean = loaded.where((t) => isCleanSong(t)).toList();
      if (clean.isEmpty) return false;
      final ok = clean
          .where((t) =>
              matchesTrack(t) &&
              !artistsOfTrack(t).every(isRejectedRegionalArtist))
          .length;
      if (ok * 2 < clean.length) return false;
    }

    final credited = <String>{...artistsOfItem(item)};
    _addTitleArtistMatches(item.title.toLowerCase(), credited);
    final rejectedCount = credited.where(isRejectedRegionalArtist).length;
    final positiveCount = credited
        .where((a) => playedArtist(a) || languageArtists.contains(a))
        .length;
    if (rejectedCount > 0 && rejectedCount >= positiveCount) return false;
    if (positiveCount == 0 &&
        !matchesAllowedScripts('${item.title} ${item.subtitle}')) {
      return false;
    }
    return true;
  }

  List<HomeSection> _enforceDisplayOrderRules({
    required List<HomeSection> sections,
    required List<Track> trending,
    required Set<String> pagedSectionIds,
    required List<HomeItem> Function(HomeSection) refillPoolFor,
    required bool allowChristmas,
  }) {
    final visibleTrending = trending.take(5).toList();
    final trendingIds = visibleTrending.map((t) => t.id).toSet();
    final trendingKeys =
        visibleTrending.map(MusicQualityFilter.songKey).toSet();

    List<HomeSection> cleanChain(
      List<HomeSection> chain, {
      Set<String> initialPrevIds = const {},
      Set<String> initialPrevKeys = const {},
    }) {
      final out = <HomeSection>[];
      var prevIds = initialPrevIds;
      var prevKeys = initialPrevKeys;

      for (final shelf in chain) {
        final personal = isPersonalShelf(shelf);
        final kept = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in shelf.items) {
          if (kept.length >= kMaxHomeRowItems) break;
          if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
          if (!_admitItem(
            item,
            seenIds: seenIds,
            seenKeys: seenKeys,
            artistCounts: personal ? null : artistCounts,
            maxPerArtist: personal ? null : 2,
          )) {
            continue;
          }
          kept.add(item);
        }
        if (kept.length < kMinHomeRowItems) {
          final pool = refillPoolFor(shelf);
          if (pool.isNotEmpty) {
            _refillFrom(
              target: kept,
              pool: pool,
              prevIds: prevIds,
              prevKeys: prevKeys,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: personal ? null : artistCounts,
              maxPerArtist: personal ? null : 2,
              allowChristmas: allowChristmas,
            );
          }
        }
        if (kept.length >= kMinHomeRowItems) {
          out.add(_copySection(shelf, kept));
          (prevIds, prevKeys) = _neighbourKeys(kept);
        }
      }
      return out;
    }

    final firstPage = cleanChain(
      sections.where((s) => !pagedSectionIds.contains(s.id)).toList(),
    );

    // Last first-page row sits immediately above Trending: never repeat
    // visible Trending songs there. If trimming drops it below 4, try
    // same-type refill excluding both the previous row and Trending; else drop
    // it and check the new last row.
    if (trendingIds.isNotEmpty) {
      while (firstPage.isNotEmpty) {
        final last = firstPage.last;
        final hasOverlap = last.items
            .any((i) => _overlapsNeighbour(i, trendingIds, trendingKeys));
        if (!hasOverlap) break;

        final personal = isPersonalShelf(last);
        final (prevIds, prevKeys) = firstPage.length >= 2
            ? _neighbourKeys(firstPage[firstPage.length - 2].items)
            : (const <String>{}, const <String>{});
        final blockedIds = {...prevIds, ...trendingIds};
        final blockedKeys = {...prevKeys, ...trendingKeys};

        final trimmed = <HomeItem>[];
        final seenIds = <String>{};
        final seenKeys = <String>{};
        final artistCounts = <String, int>{};
        for (final item in last.items) {
          if (_overlapsNeighbour(item, trendingIds, trendingKeys)) continue;
          if (!_admitItem(
            item,
            seenIds: seenIds,
            seenKeys: seenKeys,
            artistCounts: personal ? null : artistCounts,
            maxPerArtist: personal ? null : 2,
          )) {
            continue;
          }
          trimmed.add(item);
        }
        if (trimmed.length < kMinHomeRowItems) {
          final pool = refillPoolFor(last);
          if (pool.isNotEmpty) {
            _refillFrom(
              target: trimmed,
              pool: pool,
              prevIds: blockedIds,
              prevKeys: blockedKeys,
              seenIds: seenIds,
              seenKeys: seenKeys,
              artistCounts: personal ? null : artistCounts,
              maxPerArtist: personal ? null : 2,
              allowChristmas: allowChristmas,
            );
          }
        }
        if (trimmed.length >= kMinHomeRowItems) {
          firstPage[firstPage.length - 1] = _copySection(last, trimmed);
          break;
        }
        firstPage.removeLast();
      }
    }

    final pagedInput =
        sections.where((s) => pagedSectionIds.contains(s.id)).toList();
    if (pagedInput.isEmpty) return firstPage;

    final (pagedStartIds, pagedStartKeys) = trendingIds.isNotEmpty
        ? (trendingIds, trendingKeys)
        : firstPage.isNotEmpty
            ? _neighbourKeys(firstPage.last.items)
            : (const <String>{}, const <String>{});
    final paged = cleanChain(
      pagedInput,
      initialPrevIds: pagedStartIds,
      initialPrevKeys: pagedStartKeys,
    );
    return [...firstPage, ...paged];
  }

  static HomeItem _videoItemFromTrack(Track t) {
    final raw = itemFromTrack(t);
    return HomeItem(
      id: raw.id,
      videoId: t.id,
      title: raw.title,
      subtitle: raw.subtitle,
      artworkUrl: raw.artworkUrl,
      contentType: HomeContentType.video,
      artists: raw.artists,
      playability: Playability.playable,
      supportLevel: raw.supportLevel,
      videoType: t.videoType,
      artistChannel: t.artistChannel,
      durationMs: t.durationMs,
      albumId: t.albumId,
    );
  }

  static void _refillFrom({
    required List<HomeItem> target,
    required List<HomeItem> pool,
    required Set<String> prevIds,
    required Set<String> prevKeys,
    required Set<String> seenIds,
    required Set<String> seenKeys,
    Map<String, int>? artistCounts,
    int? maxPerArtist,
    bool allowChristmas = true,
  }) {
    for (final item in pool) {
      if (target.length >= kMinHomeRowItems) break;
      if (!allowChristmas && isChristmasTitle(item.title)) continue;
      if (_overlapsNeighbour(item, prevIds, prevKeys)) continue;
      if (!_admitItem(
        item,
        seenIds: seenIds,
        seenKeys: seenKeys,
        artistCounts: artistCounts,
        maxPerArtist: maxPerArtist,
      )) {
        continue;
      }
      target.add(item);
    }
  }

  static bool _overlapsNeighbour(
    HomeItem item,
    Set<String> prevIds,
    Set<String> prevKeys,
  ) {
    if (prevIds.contains(item.id)) return true;
    if (item.videoId != null && prevIds.contains(item.videoId)) return true;
    for (final key in itemSongKeys(item)) {
      if (prevKeys.contains(key)) return true;
    }
    return false;
  }

  static (Set<String>, Set<String>) _neighbourKeys(List<HomeItem> items) {
    final ids = <String>{};
    final keys = <String>{};
    for (final item in items) {
      ids.add(item.id);
      if (item.videoId != null) ids.add(item.videoId!);
      keys.addAll(itemSongKeys(item));
    }
    return (ids, keys);
  }

  static bool _admitItem(
    HomeItem item, {
    required Set<String> seenIds,
    required Set<String> seenKeys,
    Map<String, int>? artistCounts,
    int? maxPerArtist,
  }) {
    if (seenIds.contains(item.id)) return false;
    if (item.videoId != null && seenIds.contains(item.videoId)) return false;
    final keys = itemSongKeys(item);
    for (final key in keys) {
      if (seenKeys.contains(key)) return false;
    }
    if (artistCounts != null && maxPerArtist != null) {
      final primary = artistsOfItem(item).firstOrNull;
      if (primary != null && (artistCounts[primary] ?? 0) >= maxPerArtist) {
        return false;
      }
      if (primary != null) {
        artistCounts[primary] = (artistCounts[primary] ?? 0) + 1;
      }
    }
    seenIds.add(item.id);
    if (item.videoId != null) seenIds.add(item.videoId!);
    seenKeys.addAll(keys);
    return true;
  }

  static HomeSection _copySection(HomeSection shelf, List<HomeItem> items) =>
      HomeSection(
        id: shelf.id,
        title: shelf.title,
        items: items,
        presentation: shelf.presentation,
        sourcePath: shelf.sourcePath,
        renderer: shelf.renderer,
        sourceSubtitle: shelf.sourceSubtitle,
        provenance: shelf.provenance,
        headerBrowseId: shelf.headerBrowseId,
      );
}

class _RegionalTagRule {
  const _RegionalTagRule(
    this.pattern, {
    required this.languages,
    required this.countries,
    required this.scripts,
  });

  final RegExp pattern;
  final Set<String> languages;
  final Set<String> countries;
  final Set<String> scripts;
}
