import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;
import 'detail_shelves_parser.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt_exp;
import 'music_video_kind.dart';
import '../auth_service.dart';
import '../auth_models.dart';
import '../../models/track.dart';
import '../../models/discover_models.dart';
import '../potoken/po_token_webview.dart';
import '../resolve_failure.dart';
import '../../models/album.dart';
import '../metadata/track_metadata_enricher.dart';
import '../explore/music_quality_filter.dart';
import '../home/home_charts.dart';
import '../../models/bitchord_page_models.dart';
import 'account_parser.dart';
import 'search_filter_params.dart';
import 'track_artist_credit.dart';

/// YouTube client types for different use cases
enum YouTubeClientType {
  webRemix, // For search and browse
  visionos, // Player (Vision Pro client, id 101 — token-free, Muzza's primary)
  androidVr, // Player (bot-gated Aug 2026, kept as fallback)
  tvEmbedded, // Player fallback
  ios, // Resolves but URLs may 403 (not in ladder)
}

/// InnerTube API client for YouTube Music

class InnerTubeService {
  InnerTubeService._internal(
      [http.Client? client,
      Duration limit = _requestTimeout,
      http.Client Function()? playerConnection,
      this._songListLimit = _songListTimeout])
      : _httpClient = _BoundedClient(client ?? http.Client(), limit),
        _connectPlayer = playerConnection ??
            (client == null ? _ownConnection : () => client);
  @visibleForTesting
  InnerTubeService.withClient(http.Client client,
      {Duration timeout = _requestTimeout,
      http.Client Function()? playerConnection,
      Duration songListTimeout = _songListTimeout})
      : this._internal(client, timeout, playerConnection, songListTimeout);
  factory InnerTubeService() => instance;
  static final InnerTubeService instance = InnerTubeService._internal();

  /// How long a request may wait for an answer, and an answer for its next
  /// piece. Calls that need less set their own, shorter limit.
  static const Duration _requestTimeout = Duration(seconds: 15);

  /// How long an artist page waits for the rest of its top songs before it
  /// makes do with those it lists itself. Less than the page's own limit, or
  /// a slow list would cost the whole page, photo and all.
  static const Duration _songListTimeout = Duration(seconds: 6);
  final Duration _songListLimit;
  static const String _apiUrl = 'https://music.youtube.com/youtubei/v1';
  static const String _origin = 'https://music.youtube.com';

  /// Language for endpoint query strings.
  ///
  /// Same source the browse context uses, so `?hl=` and `context.client.hl` can
  /// never disagree about what language the app is asking in.
  static String get _hl =>
      PlatformDispatcher.instance.locale.languageCode;
  static const String _referer = 'https://music.youtube.com/';

  // WEB_REMIX client (for search, browse)
  static const String _webRemixClientName = 'WEB_REMIX';
  // innertubex v0.1.2 parity (Metrolist's working pin, July 2026).
  static const String _webRemixClientVersion = '1.20260707.12.00';
  static const String _webRemixClientId = '67';
  static const String _webRemixUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';

  // ANDROID_VR client — the only InnerTube client that still serves
  // direct signed stream URLs without a PO token (verified Feb 2026).
  // Bump clientVersion + UA together when playback starts failing.
  // Ref: https://github.com/Tyrrrz/YoutubeExplode/pull/936
  // NOTE: client versions rotate as YouTube bot-gates old ones. If playback
  // dies with LOGIN_REQUIRED, bump these (1.60.19 died Aug 2026).
  // 1.65.10 + 1.43.32 are Metrolist's current pins (fallback ladder).
  static const String _androidVrClientName = 'ANDROID_VR';
  static const String _androidVrClientVersion = '1.65.10';
  static const String _androidVrClientId = '28';
  static const String _androidVrUserAgent =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; Quest 3 Build/SQ3A.220605.009.A1) gzip';

  // iOS client (Fallback)
  static const String _iosClientName = 'IOS';
  static const String _iosClientVersion = '20.51.39';
  static const String _iosClientId = '5';
  static const String _iosUserAgent =
      'com.google.ios.youtube/20.51.39 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)';

  // TV client — yt-dlp's current PO-token-free playback workhorse.
  static const String _tvClientName = 'TVHTML5';
  static const String _tvClientVersion = '7.20250312.16.00';
  static const String _tvClientId = '7';
  static const String _tvUserAgent =
      'Mozilla/5.0 (ChromiumStyle) Sony/BDP/1.0 CE-HTML; smartTV';
  static const String _visionUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15';

  /// Pick the stream User-Agent matching the client that signed [url].
  /// googlevideo enforces UA/client consistency on full playback.
  static String? userAgentForStreamUrl(String url) {
    if (url.contains('c=IOS')) return _iosUserAgent;
    if (url.contains('c=ANDROID_VR')) return _androidVrUserAgent;
    if (url.contains('c=ANDROID')) {
      return 'com.google.android.youtube/17.31.35 (Linux; U; Android 11) gzip';
    }
    if (url.contains('c=WEB_REMIX')) return _webRemixUserAgent;
    if (url.contains('c=TVHTML5')) return _tvUserAgent;
    if (url.contains('c=VISIONOS')) return _visionUserAgent;
    return null;
  }

  String? visitorData;
  String? cookie;

  final http.Client _httpClient;

  static const Duration _cacheDuration = Duration(minutes: 30);

  /// Browse-response memoization: TTL cache + in-flight coalescing, so
  /// Discover tabs that mount simultaneously share one network round trip.
  final Map<String, _CachedBrowseEntry> _browseCache = {};
  final Map<String, Future<Object?>> _browseInFlight = {};

  /// Album and artist pages, apart so that their number can be capped.
  final Map<String, _CachedBrowseEntry> _pageCache = {};
  static const Duration _pageTtl = Duration(minutes: 10);
  static const int _maxPages = 24;

  /// Moves on when the session changes: an answer asked for before that is not
  /// kept.
  int _browseGeneration = 0;

  Future<T> _cachedBrowse<T>(
    String key,
    Future<T> Function() fetch, {
    Duration ttl = _cacheDuration,
    Map<String, _CachedBrowseEntry>? cache,
    int? maxEntries,
    bool Function(T value)? keep,
  }) async {
    final store = cache ?? _browseCache;
    final cached = store[key];
    if (cached != null && !cached.isExpired(ttl)) {
      return cached.value as T;
    }
    final inFlight = _browseInFlight[key];
    if (inFlight != null) {
      return inFlight as Future<T>;
    }
    final generation = _browseGeneration;
    final future = fetch().then((value) {
      // An empty list is as often a bad answer as a true one: ask again.
      final wanted = keep?.call(value) ?? (value is! List || value.isNotEmpty);
      if (wanted && generation == _browseGeneration) {
        store.remove(key);
        store[key] = _CachedBrowseEntry(value);
        if (maxEntries != null && store.length > maxEntries) {
          store.remove(store.keys.first);
        }
      }
      return value;
    }).whenComplete(() {
      // block body: must not return a Future
      if (generation == _browseGeneration) _browseInFlight.remove(key);
    });
    // Store before awaiting so concurrent callers coalesce onto this future.
    _browseInFlight[key] = future;
    return future;
  }

  /// Build the context object required for all InnerTube requests
  Map<String, dynamic> _buildContext(
      {YouTubeClientType clientType = YouTubeClientType.webRemix}) {
    switch (clientType) {
      case YouTubeClientType.visionos:
        // Muzza-parity: Vision Pro client (id 101) — token-free, login-free.
        return {
          'client': {
            'clientName': 'VISIONOS',
            'clientVersion': '0.1',
            'osName': 'visionOS',
            'osVersion': '1.3.21O771',
            'deviceMake': 'Apple',
            'deviceModel': 'RealityDevice14,1',
            'hl': 'en',
            'gl': 'US',
          },
        };
      case YouTubeClientType.androidVr:
        return {
          'client': {
            'clientName': _androidVrClientName,
            'clientVersion': _androidVrClientVersion,
            'osName': 'Android',
            'osVersion': '12',
            'deviceMake': 'Oculus',
            'deviceModel': 'Quest 3',
            'androidSdkVersion': '32',
            'hl': 'en',
            'gl': 'US',
          },
        };
      case YouTubeClientType.tvEmbedded:
        return {
          'client': {
            'clientName': _tvClientName,
            'clientVersion': _tvClientVersion,
            'hl': 'en',
            'gl': 'US',
          },
        };
      case YouTubeClientType.ios:
        return {
          'client': {
            'clientName': _iosClientName,
            'clientVersion': _iosClientVersion,
            'osVersion': '18.2.22C152',
            'hl': 'en',
            'gl': 'US',
          },
        };
      case YouTubeClientType.webRemix:
        return {
          'client': {
            'clientName': _webRemixClientName,
            'clientVersion': _webRemixClientVersion,
            'hl': 'en',
            'gl': 'US',
            'platform': 'DESKTOP',
          },
          // Present in every real WEB_REMIX request, including the account
          // endpoints. Cheap to match and one less thing that can differ from
          // the client we are imitating.
          'request': {'useSsl': true},
        };
    }
  }

  /// Build headers for InnerTube requests
  Map<String, String> _buildHeaders(
      {YouTubeClientType clientType = YouTubeClientType.webRemix,
      String? visitor}) {
    String userAgent;
    String clientId;
    String clientVersion;

    switch (clientType) {
      case YouTubeClientType.visionos:
        userAgent = _visionUserAgent;
        clientId = '101';
        clientVersion = '0.1';
        break;
      case YouTubeClientType.androidVr:
        userAgent = _androidVrUserAgent;
        clientId = _androidVrClientId;
        clientVersion = _androidVrClientVersion;
        break;
      case YouTubeClientType.tvEmbedded:
        userAgent = _tvUserAgent;
        clientId = _tvClientId;
        clientVersion = _tvClientVersion;
        break;
      case YouTubeClientType.ios:
        userAgent = _iosUserAgent;
        clientId = _iosClientId;
        clientVersion = _iosClientVersion;
        break;
      case YouTubeClientType.webRemix:
        userAgent = _webRemixUserAgent;
        clientId = _webRemixClientId;
        clientVersion = _webRemixClientVersion;
        break;
    }

    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Language': 'en-US,en;q=0.9',
      'X-Goog-Api-Format-Version': '1',
      'X-YouTube-Client-Name': clientId,
      'X-YouTube-Client-Version': clientVersion,
      'X-Origin': _origin,
      'Referer': _referer,
      'Origin': _origin,
      'User-Agent': userAgent,
    };

    final id = visitor ?? visitorData;
    if (id != null) {
      headers['X-Goog-Visitor-Id'] = id;
    }

    // Muzo parity: anonymous requests carry a consent cookie; without it
    // google can serve an EU-consent-gated degraded surface.
    // Login-bound headers (Cookie + SAPISIDHASH) attach ONLY to the
    // session-bound webRemix client. The fallback ladder (visionos /
    // androidVr / tvEmbedded) is documented token-free/login-free — sending
    // login cookies there gets player 400s while browse keeps working.
    final sessionHeaders = InnerTubeService.sessionHeadersFor(
      clientType,
      AuthService().getHeaders(),
    );
    if (sessionHeaders.isNotEmpty) {
      headers.addAll(sessionHeaders);
    } else if (cookie != null && clientType == YouTubeClientType.webRemix) {
      // Legacy/Manual cookie fallback (if AuthService specific logic not used)
      headers['Cookie'] = cookie!;
    } else {
      headers['Cookie'] = 'CONSENT=YES+1';
    }

    return headers;
  }

  /// Pure auth-attach policy (unit-testable seam): session-bound clients
  /// get the login headers; login-free ladder clients never do, so a
  /// logged-in request degrades to exactly the anonymous ladder behavior.
  @visibleForTesting
  static Map<String, String> sessionHeadersFor(
    YouTubeClientType clientType,
    Map<String, String> authHeaders,
  ) {
    if (clientType == YouTubeClientType.webRemix) return authHeaders;
    return const {};
  }

  /// Search for artists
  Future<List<Track>> searchArtists(String query, {int limit = 20}) async {
    return _searchWithParams(
        query, SearchFilterParams.artists, limit);
  }

  /// Search for playlists
  Future<List<Track>> searchPlaylists(String query, {int limit = 20}) async {
    return _searchWithParams(
        query, SearchFilterParams.playlists, limit);
  }

  Future<List<Track>> _searchWithParams(
      String query, String params, int limit) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Searching "$query" with params $params');
      }
      final body = jsonEncode({
        'context': _buildContext(clientType: YouTubeClientType.webRemix),
        'query': query,
        'params': params,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/search?prettyPrint=false'),
        headers: _buildHeaders(clientType: YouTubeClientType.webRemix),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Search failed: ${response.statusCode}');
      }
      final data = jsonDecode(response.body);

      // Parse Logic - pass allowBrowseIds: true for artist/playlist search
      // This allows UC/VL/PL browse IDs to be returned for navigation purposes
      _captureVisitorData(data);
      return _parseSearchResults(data, limit, allowBrowseIds: true);
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: Search error: $e');
      rethrow;
    }
  }

  /// Search for songs on YouTube Music
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Searching for "$query"');
      }
      return await _searchWithParams(
          query, SearchFilterParams.songs, limit);
    } catch (e) {
      rethrow;
    }
  }

  /// Search for official music videos on YouTube Music (OMV / UGC)
  ///
  /// [strict] rethrows network errors so callers can surface an error state.
  /// Default false preserves the historic lenient contract relied upon by
  /// background callers (e.g. canvas resolution falls back silently).
  Future<List<Track>> searchVideos(String query,
      {int limit = 10, bool strict = false}) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Searching videos for "$query"');
      }
      return await _searchWithParams(
          query, SearchFilterParams.videos, limit);
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: searchVideos error: $e');
      if (strict) rethrow;
      return const [];
    }
  }

  /// Search for albums on YouTube Music (BitChord SearchFilter.ALBUMS parity).
  ///
  /// The filter used to be an inline literal decoding to protobuf field 11
  /// rather than field 3 - a different content type entirely, which is why this
  /// tab filled with artist profiles. See [SearchFilterParams] for why the field
  /// number is what matters, and search_filter_params_test.dart for the guard.
  Future<List<Track>> searchAlbums(String query, {int limit = 20}) async {
    return _searchWithParams(query, SearchFilterParams.albums, limit);
  }

  /// Typeahead suggestions for [input] (BitChord get_search_suggestions parity).
  ///
  /// Unfiltered by design — a suggestion is a query, the active filter applies
  /// after commit. Never throws: failures yield an empty list and the caller
  /// falls back to echoing the raw typed text.
  Future<List<String>> getSearchSuggestions(String input,
      {int limit = 8}) async {
    try {
      final trimmed = input.trim();
      if (trimmed.isEmpty) return const [];
      final body = jsonEncode({
        'context': _buildContext(clientType: YouTubeClientType.webRemix),
        'input': trimmed,
      });
      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/get_search_suggestions?prettyPrint=false'),
        headers: _buildHeaders(clientType: YouTubeClientType.webRemix),
        body: body,
      );
      if (response.statusCode != 200) return const [];
      final data = jsonDecode(response.body);
      _captureVisitorData(data);
      final out = <String>[];
      for (final renderer
          in _collectRenderers(data, 'searchSuggestionRenderer')) {
        if (out.length >= limit) break;
        final map = renderer as Map<String, dynamic>?;
        if (map == null) continue;
        // Skip entity rows (artist/album cards with thumbnails) — text only.
        final endpoint = map['navigationEndpoint']?['searchEndpoint'];
        final query = endpoint?['query']?.toString();
        String text = (query ?? '').trim();
        if (text.isEmpty) {
          final runs = map['suggestion']?['runs'] as List?;
          if (runs != null) {
            text = runs
                .map((r) => r['text']?.toString() ?? '')
                .join('')
                .trim();
          }
        }
        if (text.isNotEmpty &&
            !out.any((s) => s.toLowerCase() == text.toLowerCase())) {
          out.add(text);
        }
      }
      return out;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: getSearchSuggestions error: $e');
      }
      return const [];
    }
  }

  /// Parse search results into Track objects
  /// [allowBrowseIds] - when true, allows UC/VL/PL IDs (for artist/playlist search)
  List<Track> _parseSearchResults(Map<String, dynamic> data, int limit,
      {bool allowBrowseIds = false}) {
    final tracks = <Track>[];

    try {
      // 1. Try structured section hierarchy first
      List? contents;
      final tabs = data['contents']?['tabbedSearchResultsRenderer']?['tabs'] as List?;
      if (tabs != null && tabs.isNotEmpty) {
        contents = tabs[0]?['tabRenderer']?['content']
            ?['sectionListRenderer']?['contents'] as List?;
      }
      contents ??= data['contents']?['sectionListRenderer']?['contents'] as List?;

      if (contents != null) {
        for (final section in contents) {
          // Check standard MusicShelfRenderer
          final shelfContents = section['musicShelfRenderer']?['contents'] as List?;
          if (shelfContents != null) {
            for (final item in shelfContents) {
              if (tracks.length >= limit) break;

              if (item['musicResponsiveListItemRenderer'] != null) {
                final track = _parseTrackFromRenderer(
                    item['musicResponsiveListItemRenderer'],
                    allowBrowseIds: allowBrowseIds);
                if (track != null && !tracks.any((t) => t.id == track.id)) {
                  tracks.add(track);
                }
              } else if (item['musicTwoRowItemRenderer'] != null) {
                final track = _parseTrackFromTwoRowRenderer(
                    item['musicTwoRowItemRenderer'],
                    allowBrowseIds: allowBrowseIds);
                if (track != null && !tracks.any((t) => t.id == track.id)) {
                  tracks.add(track);
                }
              }
            }
          }

          // Check MusicCardShelfRenderer (Top Result / Hero Card - BitChord parseCardShelf parity)
          final cardShelf = section['musicCardShelfRenderer'];
          if (cardShelf != null && tracks.length < limit) {
            final titleRuns = cardShelf['title']?['runs'] as List?;
            final title = titleRuns != null && titleRuns.isNotEmpty
                ? titleRuns.map((r) => r['text']?.toString() ?? '').join('')
                : cardShelf['title']?['runs']?[0]?['text']?.toString();
            final subtitleRuns = cardShelf['subtitle']?['runs'] as List?;
            final subtitle = subtitleRuns != null && subtitleRuns.isNotEmpty
                ? subtitleRuns.map((r) => r['text']?.toString() ?? '').join('')
                : cardShelf['subtitle']?['runs']?[0]?['text']?.toString();

            String? videoId = cardShelf['onTap']?['watchEndpoint']?['videoId']?.toString() ??
                cardShelf['buttons']?[0]?['buttonRenderer']?['command']
                    ?['watchEndpoint']?['videoId']?.toString();

            // When searching for artists or playlists, the hero card contains a browseId
            // (e.g. UC... for artist, VL.../PL... for playlist) rather than a watchEndpoint videoId.
            if (videoId == null && allowBrowseIds) {
              videoId = cardShelf['onTap']?['browseEndpoint']?['browseId']?.toString() ??
                  cardShelf['buttons']?[0]?['buttonRenderer']?['command']
                      ?['browseEndpoint']?['browseId']?.toString();
            }

            final thumbnails = cardShelf['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'] as List?;
            final thumbnail = (thumbnails != null && thumbnails.isNotEmpty)
                ? thumbnails.last['url']?.toString()
                : null;

            if (videoId != null && !tracks.any((t) => t.id == videoId)) {
              final onTap = cardShelf['onTap'];
              if (allowBrowseIds ||
                  (!videoId.startsWith('UC') &&
                      !videoId.startsWith('VL') &&
                      !videoId.startsWith('PL') &&
                      !videoId.startsWith('OLAK') &&
                      !videoId.startsWith('MPREb'))) {
                tracks.insert(0, Track(
                  id: videoId,
                  trackName: title ?? 'Unknown',
                  artistName: subtitle ?? '',
                  albumName: '',
                  previewUrl: '',
                  albumArt: thumbnail ?? '',
                  source: 'youtube',
                  durationMs: 0,
                  videoType: videoTypeOf(onTap),
                  artistChannel: artistChannelOf(subtitleRuns),
                ));
              }
            }
          }

          if (tracks.length >= limit) break;
        }
      }

      // 2. Resilient fallback: if structured walk yielded no results,
      // recursively collect all musicResponsiveListItemRenderers (BitChord parser parity)
      if (tracks.isEmpty) {
        final listRenderers = _collectRenderers(data, 'musicResponsiveListItemRenderer');
        for (final renderer in listRenderers) {
          if (tracks.length >= limit) break;
          final track = _parseTrackFromRenderer(renderer, allowBrowseIds: allowBrowseIds);
          if (track != null && !tracks.any((t) => t.id == track.id)) {
            tracks.add(track);
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Parse error: $e');
      }
    }

    return tracks;
  }

  /// Parse a track from MusicResponsiveListItemRenderer
  /// [allowBrowseIds] - when true, allows UC/VL/PL IDs (for artist/playlist search)
  @visibleForTesting
  Track? parseTrackFromRendererForTest(Map<String, dynamic> renderer,
          {bool allowBrowseIds = false}) =>
      _parseTrackFromRenderer(renderer, allowBrowseIds: allowBrowseIds);

  static Track? _parseTrackFromRenderer(Map<String, dynamic> renderer,
      {bool allowBrowseIds = false, String? fallbackArtist}) {
    try {
      // Get video ID or Browse ID (for playlists/artists)
      String? videoId = renderer['playlistItemData']?['videoId'];

      // Check watch endpoint
      videoId ??= renderer['overlay']?['musicItemThumbnailOverlayRenderer']
              ?['content']?['musicPlayButtonRenderer']
          ?['playNavigationEndpoint']?['watchEndpoint']?['videoId'];

      // Check navigation endpoint (Browse ID for artists/playlists fallback)
      if (videoId == null) {
        final navEndpoint = renderer['navigationEndpoint'];
        videoId = navEndpoint?['watchEndpoint']?['videoId'] ??
            navEndpoint?['browseEndpoint']?['browseId'];
      }

      // If still null, return null (item not usable)
      if (videoId == null) return null;

      // Filter out non-playable items (artists, playlists, albums) when NOT in browse mode
      // These IDs start with specific prefixes and can't be streamed directly
      if (!allowBrowseIds &&
          (videoId.startsWith('UC') || // Artist/Channel
              videoId.startsWith('VL') || // Playlist
              videoId.startsWith('PL') || // Playlist
              videoId.startsWith('OLAK') || // Album
              videoId.startsWith('MPREb'))) {
        // Album browse ID
        if (kDebugMode) {
          debugPrint('InnerTubeService: Skipping non-playable ID: $videoId');
        }
        return null;
      }

      // Get flex columns for title and artist
      final flexColumns = renderer['flexColumns'] as List?;
      if (flexColumns == null || flexColumns.isEmpty) return null;

      // Title from first column
      String title = 'Unknown';
      final titleRuns = flexColumns[0]
              ?['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs']
          as List?;
      if (titleRuns != null && titleRuns.isNotEmpty) {
        title = titleRuns[0]['text'] ?? 'Unknown';
      }

      // Artist and Album from second column
      String artist = 'Unknown Artist';
      String album = '';

      if (flexColumns.length > 1) {
        final artistRuns = flexColumns[1]
                ?['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs']
            as List?;
        if (artistRuns != null && artistRuns.isNotEmpty) {
          final extracted = _extractCreditsFromRuns(artistRuns, trackTitle: title);
          if (extracted.artist.isNotEmpty) artist = extracted.artist;
          if (extracted.album.isNotEmpty) album = extracted.album;
        }
      }

      // A release's own rows name no artist of their own - the page header is
      // what names the artist, and on an album page the row's second flex column
      // carries something else entirely - so every track fell through to the
      // placeholder below its header, which by then already read correctly.
      // Resolution order and the "only albums have a page credit" guarantee both
      // live in the helper, so the playlist and artist paths cannot inherit it.
      artist = resolveTrackArtistCredit(
        rowArtist: artist,
        pageCredit: fallbackArtist,
      );

      // Thumbnail
      String? thumbnail;
      final thumbnails = renderer['thumbnail']?['musicThumbnailRenderer']
          ?['thumbnail']?['thumbnails'] as List?;
      if (thumbnails != null && thumbnails.isNotEmpty) {
        // Get highest quality thumbnail
        thumbnail = thumbnails.last['url'];
        // Convert to high quality if it's a YouTube thumbnail
        if (thumbnail != null &&
            thumbnail.contains('lh3.googleusercontent.com')) {
          thumbnail = thumbnail.replaceAll(RegExp(r'=w\d+-h\d+'), '=w500-h500');
        }
      }

      // Duration (from third column or fixed columns)
      int? durationMs;
      if (flexColumns.length > 2) {
        final durationText = flexColumns[2]
                ?['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs']
            ?[0]?['text'];
        if (durationText != null) {
          durationMs = _parseDuration(durationText);
        }
      }
      // Also try fixed columns
      final fixedColumns = renderer['fixedColumns'] as List?;
      if (fixedColumns != null && fixedColumns.isNotEmpty) {
        final durationText = fixedColumns[0]
                ?['musicResponsiveListItemFixedColumnRenderer']?['text']
            ?['runs']?[0]?['text'];
        if (durationText != null) {
          durationMs = _parseDuration(durationText);
        }
      }

      // Check for explicit badge [E] (BitChord parity)
      bool isExplicit = false;
      final badgeList = [
        if (renderer['badges'] is List) ...renderer['badges'] as List,
        if (renderer['subtitleBadges'] is List) ...renderer['subtitleBadges'] as List,
      ];
      for (final b in badgeList) {
        if (b is Map<String, dynamic>) {
          final inline = b['musicInlineBadgeRenderer'];
          if (inline is Map<String, dynamic>) {
            final iconType = inline['icon']?['iconType']?.toString();
            if (iconType == 'MUSIC_EXPLICIT_BADGE') {
              isExplicit = true;
              break;
            }
            final label = inline['accessibilityData']?['accessibilityData']?['label']
                ?.toString()
                .toLowerCase();
            if (label != null && label.contains('explicit')) {
              isExplicit = true;
              break;
            }
          }
        }
      }

      final rawTrack = Track(
        id: videoId,
        trackName: title,
        artistName: artist,
        albumName: album,
        albumArt: thumbnail ?? '',
        previewUrl: '', // Will be fetched when playing
        source: 'youtube',
        durationMs: durationMs,
        isExplicit: isExplicit,
        videoType: videoTypeOf(renderer['overlay']
                    ?['musicItemThumbnailOverlayRenderer']?['content']
                ?['musicPlayButtonRenderer']?['playNavigationEndpoint']) ??
            videoTypeOf(flexColumns[0]
                    ?['musicResponsiveListItemFlexColumnRenderer']?['text']
                ?['runs']?[0]?['navigationEndpoint']) ??
            videoTypeOf(renderer['navigationEndpoint']),
        albumId: rowReleaseLink(flexColumns),
        artistChannel: flexColumns.length > 1
            ? artistChannelOf(flexColumns[1]
                    ?['musicResponsiveListItemFlexColumnRenderer']?['text']
                ?['runs'])
            : null,
      );

      return TrackMetadataEnricher.sanitizeTrack(rawTrack);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Track parse error: $e');
      }
      return null;
    }
  }

  /// Parse duration string (e.g., "3:45") to milliseconds
  static int? _parseDuration(String duration) {
    try {
      final parts = duration.split(':');
      if (parts.length == 2) {
        final minutes = int.parse(parts[0]);
        final seconds = int.parse(parts[1]);
        return (minutes * 60 + seconds) * 1000;
      } else if (parts.length == 3) {
        final hours = int.parse(parts[0]);
        final minutes = int.parse(parts[1]);
        final seconds = int.parse(parts[2]);
        return (hours * 3600 + minutes * 60 + seconds) * 1000;
      }
    } catch (_) {}
    return null;
  }

  /// Get player response for a video (contains stream URLs)
  /// Uses ANDROID_VR client which doesn't require authentication
  Future<Map<String, dynamic>> getPlayer(String videoId) async {
    // Try ANDROID_VR first (no auth required)
    try {
      if (kDebugMode) {
        debugPrint(
            'InnerTubeService: Getting player for $videoId using ANDROID_VR');
      }

      final result =
          await _getPlayerWithClient(videoId, YouTubeClientType.androidVr);

      // Check if playable
      final status = result['playabilityStatus']?['status'];
      if (status == 'OK') {
        return result;
      }

      // If not OK, try iOS client as fallback
      if (kDebugMode) {
        debugPrint(
            'InnerTubeService: ANDROID_VR failed ($status), trying iOS client');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: ANDROID_VR error: $e, trying iOS');
      }
    }

    // Fallback to iOS client
    try {
      final result = await _getPlayerWithClient(videoId, YouTubeClientType.ios);
      return result;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: iOS client also failed: $e');
      }
      rethrow;
    }
  }

  /// Get player response with specific client type
  Future<Map<String, dynamic>> _getPlayerWithClient(
      String videoId, YouTubeClientType clientType,
      {String? poToken,
      String? visitor,
      Duration timeout = const Duration(seconds: 15)}) async {
    final context = _buildContext(clientType: clientType);
    if (poToken != null && visitorData != null) {
      (context['client'] as Map<String, dynamic>)['visitorData'] = visitorData;
    }
    final body = jsonEncode({
      'context': context,
      'videoId': videoId,
      'racyCheckOk': true,
      'contentCheckOk': true,
      if (poToken != null)
        'playbackContext': {
          'contentPlaybackContext': {
            if (_signatureTimestamp != null)
              'signatureTimestamp': _signatureTimestamp,
            'html5Preference': 'HTML5_PREF_WANTS',
          },
        },
      if (poToken != null) 'serviceIntegrityDimensions': {'poToken': poToken},
    });

    // Bounded: a stalled player POST must degrade to the fallback ladder
    // (or an audible error), never an eternal spinner. Callers already
    // catch and continue on failure.
    // The token-free clients have a connection of their own (see
    // [_playerConnection]).
    final connection = clientType == YouTubeClientType.visionos ||
            clientType == YouTubeClientType.androidVr
        ? _playerConnection
        : _httpClient;
    final response = await connection
        .post(
          Uri.parse('$_apiUrl/player?prettyPrint=false'),
          headers: _buildHeaders(clientType: clientType, visitor: visitor),
          body: body,
        )
        .timeout(timeout);

    if (response.statusCode != 200) {
      var reason = 'request refused';
      try {
        final message = jsonDecode(response.body)['error']['message'];
        if (message is String) reason = _shortReason(message);
      } catch (_) {}
      throw ResolveFailure(
        clientType.name,
        status: response.statusCode,
        reason: reason,
        // 400 "Precondition check failed." is about the id sent, for every song.
        refusedSession:
            response.statusCode == 400 || reason.contains('Precondition'),
      );
    }

    return jsonDecode(response.body);
  }

  int? _signatureTimestamp;
  DateTime? _signatureFetchedAt;

  /// YouTube player JS signature timestamp — WEB clients require it in
  /// playbackContext or /player answers UNPLAYABLE.
  Future<int?> _getSignatureTimestamp() async {
    final cached = _signatureTimestamp;
    if (cached != null &&
        _signatureFetchedAt != null &&
        DateTime.now().difference(_signatureFetchedAt!) <
            const Duration(hours: 6)) {
      return cached;
    }
    try {
      final iframe = await _httpClient
          .get(Uri.parse('https://www.youtube.com/iframe_api'))
          .timeout(const Duration(seconds: 8));
      final hashMatch = RegExp(r'/s/player/([a-zA-Z0-9_-]+)/')
          .firstMatch(iframe.body)
          ?.group(1);
      if (hashMatch == null) return null;
      final playerJs = await _httpClient
          .get(Uri.parse(
              'https://www.youtube.com/s/player/$hashMatch/player_ias.vflset/en_GB/base.js'))
          .timeout(const Duration(seconds: 8));
      final stsMatch =
          RegExp(r'signatureTimestamp\s*=\s*(\d+)').firstMatch(playerJs.body);
      if (stsMatch == null) return null;
      _signatureTimestamp = int.parse(stsMatch.group(1)!);
      _signatureFetchedAt = DateTime.now();
      if (kDebugMode) {
        debugPrint('InnerTubeService: signatureTimestamp=$_signatureTimestamp');
      }
      return _signatureTimestamp;
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: sigTimestamp failed: $e');
      return null;
    }
  }

  /// Drop session-bound state after a login/logout flip. visitorData is
  /// captured once per session; a stale anonymous visitorData sent with
  /// login cookies (or vice versa) makes /player reject playback while
  /// browse keeps working. The next request re-captures from the live
  /// session. Frozen player logic untouched — this only clears the cache.
  void resetSession() {
    visitorData = null;
    _session++;
    _playbackVisitor = null;
    _visitorFlight = null;
    _refusedVisitors.clear();
    _replaceConnection(_playerConnection);
    unawaited(_removeSavedVisitor());
    _browseGeneration++;
    _browseCache.clear();
    _pageCache.clear();
    _browseInFlight.clear();
    if (kDebugMode) {
      debugPrint('InnerTubeService: session reset (auth flip)');
    }
  }

  String? _detectedCountry;

  /// Connection country passively observed from InnerTube browse/chart
  /// responses (e.g. `IN` when an `en-US` phone connects from India). Zero
  /// extra network requests.
  String? get detectedCountry => _detectedCountry;

  @visibleForTesting
  set debugDetectedCountry(String? value) => _detectedCountry = value;

  static final RegExp _isoCountry = RegExp(r'^[A-Z]{2}$');

  /// Extract the server's observed 2-letter country code from an InnerTube
  /// response (`responseContext.serviceTrackingParams` `gl`/`country` or
  /// selected chart country picker option). Returns null for worldwide (`ZZ`).
  static String? countryFromResponse(Map<String, dynamic> data) {
    final ctx = data['responseContext'];
    if (ctx is Map<String, dynamic>) {
      final tracking = ctx['serviceTrackingParams'];
      if (tracking is List) {
        for (final entry in tracking) {
          if (entry is! Map<String, dynamic>) continue;
          final params = entry['params'];
          if (params is! List) continue;
          for (final p in params) {
            if (p is! Map<String, dynamic>) continue;
            final key = (p['key'] as String?)?.toLowerCase();
            if (key == 'gl' || key == 'country' || key == 'c_country') {
              final val = (p['value'] as String?)?.trim().toUpperCase();
              if (val != null && val != 'ZZ' && _isoCountry.hasMatch(val)) {
                return val;
              }
            }
          }
        }
      }
    }
    for (final option
        in _collectRenderers(data, 'musicMultiSelectMenuItemRenderer')) {
      if (option['selected'] != true) continue;
      final val = (option['formItemEntityKey'] as String?)?.trim().toUpperCase();
      if (val != null && val != 'ZZ' && _isoCountry.hasMatch(val)) {
        return val;
      }
    }
    // Charts names the picked country on its button, and the matching option
    // carries the code inside an encoded key. Works in every language.
    final picked = _collectRenderers(data, 'musicSortFilterButtonRenderer')
        .map((b) => _runsText(b['title']))
        .where((t) => t.isNotEmpty)
        .toSet();
    if (picked.isEmpty) return null;
    for (final option
        in _collectRenderers(data, 'musicMultiSelectMenuItemRenderer')) {
      if (!picked.contains(_runsText(option['title']))) continue;
      final val = _countryInKey(option['formItemEntityKey']);
      if (val != null && val != 'ZZ') return val;
    }
    return null;
  }

  static String _runsText(dynamic title) {
    final runs = title is Map ? title['runs'] : null;
    return runs is List
        ? runs.map((r) => r is Map ? r['text'] ?? '' : '').join().trim()
        : '';
  }

  static final RegExp _countryKey = RegExp(r'country_menu_\d+([A-Z]{2})');

  static String? _countryInKey(dynamic key) {
    if (key is! String) return null;
    try {
      final raw = base64Url.decode(
          base64Url.normalize(Uri.decodeComponent(key)));
      return _countryKey.firstMatch(latin1.decode(raw))?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<String?>? _countryRequest;
  DateTime? _countryFailedAt;

  /// The country YouTube serves this connection, or null when it cannot be
  /// read. Asked once per run; a failure is not repeated for ten minutes.
  Future<String?> connectionCountry() {
    final failed = _countryFailedAt;
    if (_detectedCountry != null ||
        (failed != null &&
            DateTime.now().difference(failed) < const Duration(minutes: 10))) {
      return Future.value(_detectedCountry);
    }
    return _countryRequest ??=
        _askCountry().whenComplete(() => _countryRequest = null);
  }

  Future<String?> _askCountry() async {
    try {
      await _fetchChartPage(null, null).timeout(const Duration(seconds: 6));
    } catch (_) {} // Unknown is handled as unknown, never guessed.
    if (_detectedCountry == null) _countryFailedAt = DateTime.now();
    return _detectedCountry;
  }

  void _captureCountry(Map<String, dynamic> data) {
    final found = countryFromResponse(data);
    if (found != null) _detectedCountry = found;
  }

  /// Capture visitorData from any InnerTube response's responseContext so
  /// PO-token player requests can bind to the same session.
  void _captureVisitorData(Map<String, dynamic> data) {
    _captureCountry(data);
    if (visitorData != null) return;
    final ctx = data['responseContext'];
    if (ctx is Map<String, dynamic>) {
      final vd = ctx['visitorData'];
      if (vd is String && vd.isNotEmpty) {
        visitorData = vd;
        if (kDebugMode) debugPrint('InnerTubeService: visitorData captured');
      }
    }
  }

  Future<void> _ensureVisitorData() async {
    if (visitorData != null) return;
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$_apiUrl/browse?prettyPrint=false'),
            headers: _buildHeaders(),
            body: jsonEncode(
                {'context': _buildContext(), 'browseId': 'FEmusic_home'}),
          )
          // Unbounded POSTs stall app start forever on hostile networks;
          // a miss just means the next call retries (callers tolerate null).
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        _captureVisitorData(jsonDecode(response.body));
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: visitorData fetch failed: $e');
      }
    }
  }

  // ── The connection player requests go over ───────────────────────────────
  //
  // "Not a bot" is a verdict on the connection: once given, every request on it
  // is refused, whatever the song and whatever the id, while the same request on
  // a new connection is answered. So these requests share theirs with nothing
  // else, and a refused one is replaced.

  final http.Client Function() _connectPlayer;
  late http.Client _playerConnection = _connectPlayer();

  static http.Client _ownConnection() => _PlayerConnection();

  /// Only [refused]: another request may have replaced it already.
  void _replaceConnection(http.Client refused) {
    if (!identical(refused, _playerConnection)) return;
    _playerConnection = _connectPlayer();
    if (refused is _PlayerConnection) refused.retire();
  }

  // ── The id a player request carries ─────────────────────────────────────
  //
  // About one anonymous visitorData in ten is refused by the player for every
  // song, for as long as it is used; a new one works. So the player keeps its
  // own id, replaces it when it is refused, and remembers the one that worked,
  // so that a fresh start needs no request for one.

  static const String playbackVisitorPref = 'playback_visitor_id';

  String? _playbackVisitor;
  String? _savedVisitor;
  final Set<String> _refusedVisitors = <String>{};
  Future<String?>? _visitorFlight;

  /// Moves on at sign-in and sign-out: what was found before is not kept.
  int _session = 0;

  /// Gets ready what the first tap needs. Never awaited by app start.
  Future<void> warmUp() async {
    try {
      await _playbackVisitorId();
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: warmUp failed: $e');
    }
  }

  /// The listener is trying again after a failure: do not reuse the id, nor the
  /// connection.
  void forgetPlaybackSession() {
    _replaceConnection(_playerConnection);
    final id = _playbackVisitor;
    if (id != null) _refuseVisitor(id);
  }

  Future<String?> _playbackVisitorId() {
    final have = _playbackVisitor;
    if (have != null) return Future<String?>.value(have);
    final running = _visitorFlight;
    if (running != null) return running;
    late final Future<String?> flight;
    flight = _findVisitorId().whenComplete(() {
      if (identical(_visitorFlight, flight)) _visitorFlight = null;
    });
    return _visitorFlight = flight;
  }

  bool _usable(String? id) =>
      id != null && id.isNotEmpty && !_refusedVisitors.contains(id);

  Future<String?> _findVisitorId() async {
    final session = _session;
    String? id;
    try {
      final prefs = await SharedPreferences.getInstance();
      id = prefs.getString(playbackVisitorPref);
      if (session == _session) _savedVisitor = id;
    } catch (_) {}
    if (!_usable(id)) id = visitorData; // the session's own saves a request
    if (!_usable(id)) id = await _freshVisitorId();
    if (session == _session) _playbackVisitor = id;
    return id;
  }

  /// A new anonymous id: the small endpoint for it, else the Home browse that
  /// used to hand one out. Asked with neither the old id nor any login.
  Future<String?> _freshVisitorId() async {
    const headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': _webRemixUserAgent,
      'X-YouTube-Client-Name': _webRemixClientId,
      'X-YouTube-Client-Version': _webRemixClientVersion,
      'Origin': _origin,
      'Referer': _referer,
      'Cookie': 'CONSENT=YES+1',
    };
    Future<String?> ask(String endpoint, Map<String, Object?> body,
        Duration limit) async {
      try {
        final response = await _httpClient
            .post(Uri.parse('$_apiUrl/$endpoint?prettyPrint=false'),
                headers: headers, body: jsonEncode(body))
            .timeout(limit);
        if (response.statusCode != 200) return null;
        final data = jsonDecode(response.body);
        final id = data['responseContext']?['visitorData'];
        return id is String && _usable(id) ? id : null;
      } catch (e) {
        if (kDebugMode) debugPrint('InnerTubeService: $endpoint failed: $e');
        return null;
      }
    }

    return await ask('visitor_id', {'context': _buildContext()},
            const Duration(seconds: 5)) ??
        await ask(
            'browse',
            {'context': _buildContext(), 'browseId': 'FEmusic_home'},
            const Duration(seconds: 12));
  }

  void _refuseVisitor(String id) {
    _refusedVisitors.add(id);
    while (_refusedVisitors.length > 20) {
      _refusedVisitors.remove(_refusedVisitors.first);
    }
    if (_playbackVisitor == id) _playbackVisitor = null;
    if (visitorData == id) visitorData = null;
    if (_savedVisitor == id) unawaited(_removeSavedVisitor());
  }

  void _keepVisitor(String id) {
    if (_savedVisitor == id) return;
    _savedVisitor = id;
    final session = _session;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (session == _session) {
          await prefs.setString(playbackVisitorPref, id);
        }
      } catch (_) {}
    }());
  }

  Future<void> _removeSavedVisitor() async {
    _savedVisitor = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(playbackVisitorPref);
    } catch (_) {}
  }

  // ── Audio links ─────────────────────────────────────────────────────────

  static const Duration _playerTimeout = Duration(seconds: 8);

  /// A direct audio link from [client] (visionOS or Android VR): no token, no
  /// login. [preferredBitrate] is an upper bound in kbps. Throws
  /// [ResolveFailure].
  Future<String> clientAudioUrl(String videoId, YouTubeClientType client,
      {int preferredBitrate = 256}) async {
    // Only visionOS's word is taken about the id.
    final judgesId = client == YouTubeClientType.visionos;
    var botAnswers = 0;
    for (var attempt = 1;; attempt++) {
      final id = await _playbackVisitorId();
      final connection = _playerConnection;
      try {
        final answer = await _getPlayerWithClient(videoId, client,
            visitor: id, timeout: _playerTimeout);
        final url =
            await _audioUrlIn(answer, videoId, client, preferredBitrate);
        if (judgesId && id != null) _keepVisitor(id);
        return url;
      } on ResolveFailure catch (failure) {
        if (failure.refusedConnection) {
          _replaceConnection(connection);
          // Refused on a new connection as well: then it may be the id.
          if (++botAnswers > 1 && judgesId && id != null) _refuseVisitor(id);
        } else if (judgesId && failure.refusedSession) {
          if (id != null) _refuseVisitor(id);
        } else {
          rethrow;
        }
        if (attempt >= (judgesId ? 3 : 2)) rethrow;
      }
    }
  }

  /// The audio link in a /player answer, or a [ResolveFailure] saying why the
  /// answer has none.
  Future<String> _audioUrlIn(Map<String, dynamic> answer, String videoId,
      YouTubeClientType client, int preferredBitrate) async {
    final playability = answer['playabilityStatus'];
    final status = playability?['status']?.toString() ?? 'none';
    if (status != 'OK') {
      final reason = playability?['reason']?.toString() ?? '';
      final lower = reason.toLowerCase();
      final refused = lower.contains('not a bot') ||
          lower.contains('needs to be reloaded');
      throw ResolveFailure(client.name,
          reason: _shortReason('$status $reason'),
          aboutTheSong: !refused,
          refusedConnection: refused);
    }
    // Never another song than the one asked for.
    final answered = answer['videoDetails']?['videoId'];
    if (answered is String && answered != videoId) {
      throw ResolveFailure(client.name, reason: 'answered with another video');
    }
    final streamingData = answer['streamingData'];
    final url = streamingData is Map<String, dynamic>
        ? await _extractBestStream(streamingData, preferredBitrate)
        : null;
    if (url == null) {
      throw ResolveFailure(client.name, reason: 'no plain audio url');
    }
    return url;
  }

  /// The last resort: WEB_REMIX with a BotGuard PO token (which needs the
  /// player JS and a hidden WebView), then the TV client. Nothing on the way to
  /// a normal song comes here.
  Future<String> webAudioUrl(String videoId,
      {int preferredBitrate = 256}) async {
    try {
      if (visitorData == null) await _ensureVisitorData();
      await _getSignatureTimestamp();
      final pots = await PoTokenWebGenerator.instance.generateForVideo(videoId);
      final answer = await _getPlayerWithClient(
        videoId,
        YouTubeClientType.webRemix,
        poToken: pots.playerRequest,
      );
      final url = await _audioUrlIn(
          answer, videoId, YouTubeClientType.webRemix, preferredBitrate);
      final sep = url.contains('?') ? '&' : '?';
      return '$url${sep}pot=${Uri.encodeComponent(pots.streaming)}';
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: webRemix+poToken failed: $e');
      }
    }
    final answer =
        await _getPlayerWithClient(videoId, YouTubeClientType.tvEmbedded);
    return _audioUrlIn(
        answer, videoId, YouTubeClientType.tvEmbedded, preferredBitrate);
  }

  /// [reason] as it may go to the log.
  static String _shortReason(String reason) {
    final plain =
        reason.replaceAll(RegExp(r'https?://\S+'), '').trim();
    return plain.length > 80 ? plain.substring(0, 80) : plain;
  }

  /// Resolves a direct, playable video stream URL for [videoId] using InnerTube client ladder
  /// (webRemix+poToken -> VISIONOS -> ANDROID_VR -> TVHTML5 -> YoutubeExplode).
  Future<String?> getDirectVideoStreamUrl(
    String videoId, {
    int preferredHeight = 480,
  }) async {
    // 1. Primary: webRemix with PoToken
    try {
      await _ensureVisitorData();
      await _getSignatureTimestamp();
      final pots = await PoTokenWebGenerator.instance.generateForVideo(videoId);
      final playerResponse = await _getPlayerWithClient(
        videoId,
        YouTubeClientType.webRemix,
        poToken: pots.playerRequest,
      );
      final status = playerResponse['playabilityStatus'];
      if (status?['status'] == 'OK') {
        final streamingData = playerResponse['streamingData'];
        if (streamingData != null) {
          final url = _extractBestVideoStream(streamingData, preferredHeight);
          if (url != null) {
            final sep = url.contains('?') ? '&' : '?';
            debugPrint('InnerTubeService: video stream resolved via webRemix+poToken');
            return '$url${sep}pot=${Uri.encodeComponent(pots.streaming)}';
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: webRemix video stream failed: $e');
      }
    }

    // 2. Token-less client ladder
    const ladder = <YouTubeClientType>[
      YouTubeClientType.visionos,
      YouTubeClientType.androidVr,
      YouTubeClientType.tvEmbedded,
      YouTubeClientType.ios,
    ];
    for (final client in ladder) {
      try {
        final playerResponse = await _getPlayerWithClient(videoId, client);
        final status = playerResponse['playabilityStatus'];
        if (status?['status'] != 'OK') {
          continue;
        }
        final streamingData = playerResponse['streamingData'];
        if (streamingData == null) continue;
        final url = _extractBestVideoStream(streamingData, preferredHeight);
        if (url != null) {
          debugPrint('InnerTubeService: video stream resolved via $client');
          return url;
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('InnerTubeService: $client video stream failed: $e');
        }
      }
    }

    // 3. Resilient fallback via YoutubeExplode
    try {
      final yt = yt_exp.YoutubeExplode();
      try {
        final manifest = await yt.videos.streamsClient.getManifest(videoId);
        final muxed = manifest.muxed.sortByVideoQuality();
        if (muxed.isNotEmpty) {
          final chosen = muxed.firstWhere(
            (s) => s.videoQuality.index <= 4, // 360p - 720p range
            orElse: () => muxed.first,
          );
          debugPrint('InnerTubeService: video stream resolved via YoutubeExplode muxed');
          return chosen.url.toString();
        }
        final videoOnly = manifest.videoOnly
            .where((s) => s.container.name == 'mp4' || s.container.name == 'webm')
            .toList();
        if (videoOnly.isNotEmpty) {
          debugPrint('InnerTubeService: video stream resolved via YoutubeExplode video-only');
          return videoOnly.first.url.toString();
        }
      } finally {
        yt.close();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: YoutubeExplode fallback failed: $e');
      }
    }

    return null;
  }

  /// Extracts the best looping video stream from InnerTube streamingData.
  /// Prefers lightweight 360p or 480p MP4 formats (hardware-decoded, low bandwidth),
  /// falling back to WebM if MP4 is unavailable.
  String? _extractBestVideoStream(
      Map<String, dynamic> streamingData, int preferredHeight) {
    // 1. Check adaptive formats (video-only)
    final adaptiveFormats = streamingData['adaptiveFormats'] as List?;
    if (adaptiveFormats != null && adaptiveFormats.isNotEmpty) {
      final videoFormats = adaptiveFormats.where((f) {
        final mimeType = f['mimeType'] as String?;
        return mimeType != null &&
            (mimeType.startsWith('video/mp4') || mimeType.startsWith('video/webm')) &&
            f['url'] != null;
      }).toList();

      if (videoFormats.isNotEmpty) {
        // Sort: prefer mp4 over webm, then closest height to preferredHeight
        videoFormats.sort((a, b) {
          final isMp4A = (a['mimeType'] as String? ?? '').startsWith('video/mp4') ? 0 : 1;
          final isMp4B = (b['mimeType'] as String? ?? '').startsWith('video/mp4') ? 0 : 1;
          if (isMp4A != isMp4B) return isMp4A.compareTo(isMp4B);
          final hA = (a['height'] as int? ?? 360) - preferredHeight;
          final hB = (b['height'] as int? ?? 360) - preferredHeight;
          return hA.abs().compareTo(hB.abs());
        });
        return videoFormats.first['url'] as String?;
      }
    }

    // 2. Check muxed formats (video + audio) as fallback
    final formats = streamingData['formats'] as List?;
    if (formats != null && formats.isNotEmpty) {
      final videoFormats = formats.where((f) {
        final mimeType = f['mimeType'] as String?;
        return mimeType != null &&
            (mimeType.startsWith('video/mp4') || mimeType.startsWith('video/webm')) &&
            f['url'] != null;
      }).toList();

      if (videoFormats.isNotEmpty) {
        videoFormats.sort((a, b) {
          final isMp4A = (a['mimeType'] as String? ?? '').startsWith('video/mp4') ? 0 : 1;
          final isMp4B = (b['mimeType'] as String? ?? '').startsWith('video/mp4') ? 0 : 1;
          if (isMp4A != isMp4B) return isMp4A.compareTo(isMp4B);
          final hA = (a['height'] as int? ?? 360) - preferredHeight;
          final hB = (b['height'] as int? ?? 360) - preferredHeight;
          return hA.abs().compareTo(hB.abs());
        });
        return videoFormats.first['url'] as String?;
      }
    }

    return null;
  }

  // Legacy Piped method removed. Use PipedService class.

  /// Helper to extract best stream from InnerTube response
  Future<String?> _extractBestStream(
      Map<String, dynamic> streamingData, int preferredBitrate) async {
    // Prefer adaptive formats for audio-only streams
    final adaptiveFormats = streamingData['adaptiveFormats'] as List?;
    if (adaptiveFormats != null && adaptiveFormats.isNotEmpty) {
      // Filter audio-only formats
      final audioFormats = adaptiveFormats.where((f) {
        final mimeType = f['mimeType'] as String?;
        return mimeType != null && mimeType.startsWith('audio/');
      }).toList();

      if (audioFormats.isNotEmpty) {
        // Sort by bitrate (descending)
        audioFormats.sort((a, b) {
          final bitrateA = a['bitrate'] as int? ?? 0;
          final bitrateB = b['bitrate'] as int? ?? 0;
          return bitrateB.compareTo(bitrateA);
        });

        // Find closest to preferred bitrate
        Map<String, dynamic>? bestFormat;
        for (final format in audioFormats) {
          final bitrate = (format['bitrate'] as int? ?? 0) ~/ 1000;
          if (bitrate <= preferredBitrate || bestFormat == null) {
            bestFormat = format;
            if (bitrate <= preferredBitrate) break;
          }
        }

        // Only return if it contains a signature/url that looks usable
        // Note: We are not deciphering signatures here. If 'signatureCipher' is present instead of 'url',
        // it means we need decryption which we are skipping in favor of Piped fallback.
        if (bestFormat?['url'] != null) {
          return bestFormat!['url'];
        }
      }
    }
    return null;
  }

  /// Raw browse endpoint for dedicated sources (e.g. the Home feed).
  /// Additive passthrough — no parsing here; the caller owns semantics.
  ///
  /// Muzo-parity browse context: dynamic clientVersion (1.YYYYMMDD.01.00),
  /// platform-locale hl, no gl override (hardcoded gl=US served US-centric
  /// content to every user), playbackContext with the real signature
  /// timestamp, CONSENT cookie when no auth is present. Player contexts
  /// keep the frozen static clientVersion — the playback pipeline
  /// (BotGuard/PO token) is version-sensitive and deliberately untouched.
  Future<Map<String, dynamic>> browseJson(String browseId,
      {String? params}) async {
    await _ensureVisitorData();
    // Signature timestamp for playbackContext — best-effort, cached 6h.
    if (_signatureTimestamp == null) {
      await _getSignatureTimestamp();
    }
    final response = await _httpClient.post(
      Uri.parse('$_apiUrl/browse?prettyPrint=false'),
      headers: _buildHeaders(),
      body: jsonEncode({
        'context': _buildBrowseContext(),
        'browseId': browseId,
        if (params != null && params.isNotEmpty) 'params': params,
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Browse $browseId failed: ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) {
      _captureVisitorData(decoded);
      return decoded;
    }
    throw Exception('Browse $browseId returned unexpected payload');
  }

  /// Next page of a browse surface (Home's section list) after [token].
  /// Sent both ways YouTube Music has accepted it - query `ctoken`/
  /// `continuation`/`type=next` and a body `continuation` - as Metrolist and
  /// BitChord do.
  Future<Map<String, dynamic>> browseContinuationJson(String token) async {
    await _ensureVisitorData();
    final enc = Uri.encodeQueryComponent(token);
    final response = await _httpClient.post(
      Uri.parse(
          '$_apiUrl/browse?prettyPrint=false&ctoken=$enc&continuation=$enc&type=next'),
      headers: _buildHeaders(),
      body: jsonEncode({
        'context': _buildBrowseContext(),
        'continuation': token,
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Browse continuation failed: ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw Exception('Browse continuation returned unexpected payload');
  }

  /// Browse-only context (Muzo v3.9 parity). Dynamic clientVersion —
  /// stale versions receive a degraded/limited Home surface.
  Map<String, dynamic> _buildBrowseContext() {
    final now = DateTime.now();
    final clientVersion =
        '1.${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.01.00';
    final hl = PlatformDispatcher.instance.locale.languageCode;

    final context = <String, dynamic>{
      'client': {
        'clientName': _webRemixClientName,
        'clientVersion': clientVersion,
        'hl': hl,
        'platform': 'DESKTOP',
      },
      'user': {},
      // Real signature timestamp (Muzo approximates with now-86400s; ours
      // comes from the player JS pipeline and is fresher).
      if (_signatureTimestamp != null)
        'playbackContext': {
          'contentPlaybackContext': {
            'signatureTimestamp': _signatureTimestamp,
          },
        },
    };
    if (visitorData != null) {
      (context['client'] as Map<String, dynamic>)['visitorData'] = visitorData;
    }
    // `context.user` is how the channel actually reaches the API. It used to be
    // sent as an empty object, which works right up until the signed-in account
    // is a brand channel: the request is then attributed to the personal
    // channel and Google either 401s or quietly serves the wrong feed.
    context['user'] = browseUserContext(_authDataSyncId);
    return context;
  }

  /// Build the `context.user` block for a browse request.
  ///
  /// Pure and separated out so the rule is pinned by tests rather than being
  /// re-derived inside a private builder nobody can reach.
  ///
  /// `lockedSafetyMode: false` is unconditional: it is what the real client
  /// sends and it affects which results are eligible, so omitting it silently
  /// narrows the feed.
  ///
  /// [dataSyncId] becomes `onBehalfOfUser` and is NEVER inferred. Google answers
  /// an `onBehalfOfUser` it cannot tie back to the cookie with a 401, and that
  /// 401 is indistinguishable from a broken app - so an absent value means the
  /// field is absent, not defaulted.
  @visibleForTesting
  static Map<String, dynamic> browseUserContext(String? dataSyncId) {
    // Trim before testing: a whitespace-only id would otherwise pass an
    // isNotEmpty check and be sent, and Google answers an onBehalfOfUser it
    // cannot tie to the cookie with a 401.
    final sync = dataSyncId?.trim();
    return {
      'lockedSafetyMode': false,
      if (sync != null && sync.isNotEmpty) 'onBehalfOfUser': sync,
    };
  }

  /// The signed-in channel's dataSyncId, read from [AuthService] at call time.
  ///
  /// Read per request rather than cached: an account or channel switch has to
  /// take effect on the very next call, and a stale value here would send a
  /// personalized request under an identity the user already moved off.
  String? get _authDataSyncId {
    try {
      return AuthService().dataSyncId;
    } catch (_) {
      // Auth not initialized yet - anonymous is the correct answer.
      return null;
    }
  }

  /// Get home/browse content (trending, recommendations)
  Future<List<Track>> getHomeTracks({int limit = 20}) async {
    try {
      final body = jsonEncode({
        'context': _buildContext(),
        'browseId': 'FEmusic_home',
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Browse failed: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      return _parseHomeResults(data, limit);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Home error: $e');
      }
      rethrow;
    }
  }

/// The signed-in viewer: display name, email and avatar.
  ///
  /// This is the only endpoint that answers "who is signed in" with something a
  /// person would recognise. The cookie jar carries none of it, which is why
  /// accounts otherwise have to render as an unnamed placeholder.
  ///
  /// Throws on a non-200. Callers use that as validation: a session the API
  /// will not describe is a session that will not work, and finding out here
  /// beats persisting a broken account the user has to sign out of.
  Future<AccountIdentity> fetchAccountIdentity(
      {Map<String, String>? authHeaders, bool diagnostics = true}) async {
    final response = await _httpClient
        .post(
          Uri.parse('$_apiUrl/account/account_menu?prettyPrint=false&hl=$_hl'),
          // MERGED, not replaced. A caller validating a candidate session has
          // only Cookie + Authorization to contribute; replacing the header map
          // with those two drops User-Agent, X-YouTube-Client-Name/Version,
          // Origin and Referer, and the API answers 200 with an envelope that is
          // not an account header at all. Every request to this API needs the
          // standard set AND the session headers.
          headers: mergeAuthHeaders(_buildHeaders(), authHeaders),
          body: jsonEncode({'context': _buildContext()}),
        )
        // Bounded because this call gates whether a sign-in is committed, and
        // an un-timed stall there holds the login screen open forever.
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception(
          'account_menu failed: ${response.statusCode}');
    }
    final identity = AccountParser.parseIdentity(jsonDecode(response.body));
    if (identity == null) {
      // Say what we actually got. A bare "no account header" gave a live log
      // nothing to work with, and this is the failure that decides whether a
      // sign-in is committed.
      if (diagnostics) debugPrint(_describeEnvelope('account_menu', response.body));
      throw Exception('account_menu returned no account header');
    }
    return identity;
  }

  /// A short, safe summary of a response we could not read.
  ///
  /// Truncated hard on purpose: this is diagnostic output, and an InnerTube
  /// response can be large enough to matter in a log buffer.
  static String _describeEnvelope(String endpoint, String body) {
    try {
      final decoded = jsonDecode(body);
      final response = decoded is Map ? decoded['response'] : null;
      final keys = response is Map ? response.keys.toList() : const [];
      final actions = response is Map ? response['actions'] : null;
      return 'InnerTubeService: $endpoint envelope unreadable. '
          'response keys=$keys'
          '${actions is List ? ' actionCount=${actions.length}' : ''}'
          ' first=${_firstRendererName(actions)}'
          ' body[0,400]=${body.length > 400 ? body.substring(0, 400) : body}';
    } catch (e) {
      return 'InnerTubeService: $endpoint body is not JSON ($e). '
          'body[0,400]=${body.length > 400 ? body.substring(0, 400) : body}';
    }
  }

  /// The renderer name of the first entry in a list, if it has exactly one key.
  static String _firstRendererName(dynamic list) {
    if (list is! List || list.isEmpty) return 'none';
    final first = list.first;
    if (first is Map && first.length == 1) return first.keys.first.toString();
    return 'unrecognised';
  }

  /// Layer a candidate session's headers over the standard set.
  ///
  /// Merged, never replaced. This is the whole reason the first sign-in
  /// validation failed on device: a caller validating a jar has only `Cookie`
  /// and `Authorization` to contribute, and handing those in as the whole
  /// header map silently dropped User-Agent, X-YouTube-Client-Name/Version,
  /// Origin and Referer. The API then answers 200 with an envelope that is not
  /// an account header, so a genuinely signed-in user was told the sign-in
  /// could not be verified.
  ///
  /// Session headers win on conflict, because the whole point is to describe a
  /// session other than the one currently loaded.
  @visibleForTesting
  static Map<String, String> mergeAuthHeaders(
    Map<String, String> standard,
    Map<String, String>? session,
  ) =>
      session == null || session.isEmpty
          ? Map<String, String>.of(standard)
          : {...standard, ...session};

  /// Every channel this session can act as: its own, plus brand channels.
  ///
  /// Returns an EMPTY list rather than throwing when the envelope holds nothing
  /// recognisable. Callers fall back to what the WebView page revealed, because
  /// "no channels here" and "we could not read the answer" must not be the same
  /// outcome - one is a real answer.
  Future<List<AccountChannel>> fetchAccountChannels(
      {Map<String, String>? authHeaders}) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$_apiUrl/account/accounts_list?prettyPrint=false&hl=$_hl'),
            // Merged for the same reason as account_menu: a candidate session
            // contributes Cookie/Authorization, not a replacement header set.
            headers: mergeAuthHeaders(_buildHeaders(), authHeaders),
            body: jsonEncode({'context': _buildContext()}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return const [];
      final channels = AccountParser.parseChannels(jsonDecode(response.body));
      if (channels.isEmpty) {
        debugPrint(_describeEnvelope('accounts_list', response.body));
      }
      return channels;
    } catch (e) {
      debugPrint('InnerTubeService: accounts_list unavailable: $e');
      return const [];
    }
  }

  /// New Releases shelf (albums/singles/playlists). Items carry browse or
  /// video ids - the UI routes PL/VL/OLAK ids to the playlist flow.
  Future<List<Track>> getNewReleases({int limit = 20}) {
    return _cachedBrowse('new_releases:$limit', () async {
      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: jsonEncode({
          'context': _buildContext(),
          'browseId': 'FEmusic_new_releases',
        }),
      );
      if (response.statusCode != 200) {
        throw Exception('New releases browse failed: ${response.statusCode}');
      }
      return _parseHomeResults(jsonDecode(response.body), limit,
          allowBrowseIds: true);
    });
  }

  /// Moods & Genres chips. The response nests navigation buttons at varying
  /// depths, so collect them recursively instead of hardcoding a path.
  Future<List<DiscoverMood>> getMoodsAndGenres() {
    return _cachedBrowse('moods', () async {
      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: jsonEncode({
          'context': _buildContext(),
          'browseId': 'FEmusic_moods_and_genres',
        }),
      );
      if (response.statusCode != 200) {
        throw Exception('Moods browse failed: ${response.statusCode}');
      }
      final moods = <DiscoverMood>[];
      void walk(dynamic node) {
        if (node is List) {
          for (final child in node) {
            walk(child);
          }
          return;
        }
        if (node is Map<String, dynamic>) {
          final button = node['musicNavigationButtonRenderer'];
          if (button != null) {
            final title =
                (button['buttonText']?['runs'] as List?)?.firstOrNull?['text'];
            final params =
                button['clickCommand']?['browseEndpoint']?['params'];
            if (title is String && params is String && params.isNotEmpty) {
              moods.add(DiscoverMood(title: title, params: params));
            }
            return;
          }
          node.values.forEach(walk);
        }
      }

      walk(jsonDecode(response.body));
      // Dedupe chips that repeat across sections.
      final seen = <String>{};
      return moods.where((m) => seen.add(m.params)).toList();
    });
  }

  /// Tracks/playlists for a Moods & Genres category chip.
  /// What a mood holds. These are mostly playlists, which keep their browse id:
  /// only an 11-character id is a song.
  Future<List<Track>> getMoodTracks(String params, {int limit = 30}) {
    return _cachedBrowse('mood_tracks:$params:$limit', () async {
      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: jsonEncode({
          'context': _buildContext(),
          'browseId': 'FEmusic_moods_and_genres_category',
          'params': params,
        }),
      );
      if (response.statusCode != 200) {
        throw Exception('Mood tracks failed: ${response.statusCode}');
      }
      return _parseHomeResults(jsonDecode(response.body), limit,
          allowBrowseIds: true);
    });
  }

  /// Parse home/browse results. When [allowBrowseIds] is true, playlist and
  /// album cards are kept (their ids route through the playlist flow).
  List<Track> _parseHomeResults(Map<String, dynamic> data, int limit,
      {bool allowBrowseIds = false}) {
    final tracks = <Track>[];

    try {
      final tabs =
          data['contents']?['singleColumnBrowseResultsRenderer']?['tabs'];
      if (tabs == null || tabs.isEmpty) return tracks;

      final contents = tabs[0]?['tabRenderer']?['content']
          ?['sectionListRenderer']?['contents'];
      if (contents == null) return tracks;

      for (final section in contents) {
        final carouselContents =
            section['musicCarouselShelfRenderer']?['contents'];
        if (carouselContents == null) continue;

        for (final item in carouselContents) {
          if (tracks.length >= limit) break;

          // Try MusicResponsiveListItemRenderer first
          var renderer = item['musicResponsiveListItemRenderer'];
          if (renderer != null) {
            final track = _parseTrackFromRenderer(renderer);
            if (track != null) {
              tracks.add(track);
              continue;
            }
          }

          // Try MusicTwoRowItemRenderer
          renderer = item['musicTwoRowItemRenderer'];
          if (renderer != null) {
            final track = _parseTrackFromTwoRowRenderer(renderer,
                allowBrowseIds: allowBrowseIds);
            if (track != null) {
              tracks.add(track);
            }
          }
        }

        if (tracks.length >= limit) break;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Home parse error: $e');
      }
    }

    return tracks;
  }

  /// Get Artist Details (Top Songs)
  Future<Map<String, dynamic>> getArtistDetails(String browseId) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Getting artist details for $browseId');
      }

      final body = jsonEncode({
        'context': _buildContext(),
        'browseId': browseId,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Artist browse failed: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final tracks = <Track>[];
      final albums = <Album>[];
      final singles = <Album>[];

      // Parse "Songs" section (Top Songs)
      // Usually under 'contents' -> 'singleColumnBrowseResultsRenderer' -> 'tabs' -> tab 0 -> 'sectionListRenderer'
      // Parse Header for proper Artist Name (if needed by UI, though UI passes name usually)
      // The UI uses the name passed from Search, which we fixed to be clean.
      // However, if the user navigates deep, we might want the name from details.
      // Let's stick to parsing content for now.

      // Parse "Songs" section (Top Songs)
      // Usually under 'contents' -> 'singleColumnBrowseResultsRenderer' -> 'tabs' -> tab 0 -> 'sectionListRenderer'
      final tabs =
          data['contents']?['singleColumnBrowseResultsRenderer']?['tabs'];
      if (tabs == null || tabs.isEmpty) {
        return {'tracks': [], 'albums': [], 'singles': []};
      }

      final sections = tabs[0]?['tabRenderer']?['content']
          ?['sectionListRenderer']?['contents'] as List?;

      if (sections != null) {
        for (final section in sections) {
          // 1. Check MusicShelfRenderer (List of Songs)
          final musicShelf = section['musicShelfRenderer'];
          if (musicShelf != null) {
            // We don't rely on shelf title for Artist Name.
            final contents = musicShelf['contents'] as List?;
            if (contents != null) {
              for (final item in contents) {
                final renderer = item['musicResponsiveListItemRenderer'];
                if (renderer != null) {
                  final track = _parseTrackFromRenderer(renderer);
                  if (track != null) tracks.add(track);
                }
              }
            }
          }

          // 2. Check MusicCarouselShelfRenderer (Albums/Singles)
          final carouselShelf = section['musicCarouselShelfRenderer'];
          if (carouselShelf != null) {
            final title = (carouselShelf['header']
                            ?['musicCarouselShelfBasicHeaderRenderer']?['title']
                        ?['runs']?[0]?['text'] ??
                    '')
                .toString();
            final contents = carouselShelf['contents'] as List?;

            if (contents != null) {
              final isAlbums = title.contains('Albums');
              final isSingles =
                  title.contains('Singles') || title.contains('EPs');

              if (isAlbums || isSingles) {
                for (final item in contents) {
                  final renderer = item['musicTwoRowItemRenderer'];
                  if (renderer != null) {
                    final album = _parseAlbumFromRenderer(renderer);
                    if (album != null) {
                      if (isAlbums) albums.add(album);
                      if (isSingles) singles.add(album);
                    }
                  }
                }
              }
            }
          }
        }
      }

      return {
        'tracks': tracks,
        'albums': albums,
        'singles': singles,
      };
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: Artist details error: $e');
      return {'tracks': <Track>[], 'albums': <Album>[], 'singles': <Album>[]};
    }
  }

  /// What a page's answer depends on besides its id: who is asking. The request
  /// context fixes the region and the language.
  String _pageKey(String kind, String browseId) {
    var who = 'anon';
    try {
      final auth = AuthService();
      who = '${auth.identityKey}:${auth.isLoggedIn}';
    } catch (_) {
      // Auth not initialized yet - anonymous is the correct answer.
    }
    return '$kind:$who:${cookie?.hashCode}:$browseId';
  }

  Future<http.Response> _postBrowse(String browseId) => _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: jsonEncode({
          'context': _buildContext(),
          'browseId': browseId,
        }),
      );

  /// The JSON of an answer, decoded as `response.body` would have it. For the
  /// background isolate: a page is several hundred KB, and the UI isolate is
  /// also the audio thread.
  static dynamic _decodeAnswer(Uint8List bytes, String? contentType) =>
      jsonDecode(http.Response.bytes(bytes, 200, headers: {
        if (contentType != null) 'content-type': contentType,
      }).body);

  /// Get full BitChord Artist Page Data with hero portrait, stats, bio, and carousels.
  ///
  /// Kept for ten minutes. A failure answers an empty page and is not kept, nor
  /// is a page whose full song list did not arrive.
  Future<ArtistDetailData> getArtistPageData(String browseId) async {
    try {
      final key = _pageKey('artist', browseId);
      final page = await _cachedBrowse<({ArtistDetailData data, bool whole})>(
        key,
        () => _fetchArtistPage(browseId),
        ttl: _pageTtl,
        cache: _pageCache,
        maxEntries: _maxPages,
        // Not under a key that no longer says who was asking.
        keep: (page) => page.whole && key == _pageKey('artist', browseId),
      );
      final data = page.data;
      // The lists are the caller's own: the kept page stays as it was.
      return ArtistDetailData(
        name: data.name,
        heroImageUrl: data.heroImageUrl,
        subscriberCountText: data.subscriberCountText,
        monthlyListenerCount: data.monthlyListenerCount,
        description: data.description,
        topSongs: List.of(data.topSongs),
        shelves: List.of(data.shelves),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: getArtistPageData error: $e');
      return const ArtistDetailData(
        name: 'Artist',
        heroImageUrl: '',
      );
    }
  }

  Future<({ArtistDetailData data, bool whole})> _fetchArtistPage(
      String browseId) async {
    if (kDebugMode) {
      debugPrint('InnerTubeService: Getting full artist page data for $browseId');
    }
    final response = await _postBrowse(browseId);
    if (response.statusCode != 200) {
      throw Exception('Artist browse failed: ${response.statusCode}');
    }
    final (page, moreSongsBrowseId) = await compute(
        _parseArtistPage, (response.bodyBytes, response.headers['content-type']));

    var topSongs = page.topSongs;
    var whole = true;
    if (moreSongsBrowseId != null && moreSongsBrowseId.isNotEmpty) {
      final fullSongs = await getPlaylistDetails(moreSongsBrowseId)
          .timeout(_songListLimit, onTimeout: () => const <Track>[]);
      if (fullSongs.isNotEmpty) {
        topSongs = fullSongs;
      } else {
        whole = false;
      }
    }

    return (
      data: ArtistDetailData(
        name: page.name,
        heroImageUrl: page.heroImageUrl,
        subscriberCountText: page.subscriberCountText,
        monthlyListenerCount: page.monthlyListenerCount,
        description: page.description,
        topSongs: topSongs,
        shelves: page.shelves,
      ),
      whole: whole && (topSongs.isNotEmpty || page.shelves.isNotEmpty),
    );
  }

  /// The page, with the songs it lists itself, and where the rest of them are.
  static (ArtistDetailData, String?) _parseArtistPage((Uint8List, String?) answer) {
    final data = _decodeAnswer(answer.$1, answer.$2);

    // 1. Header parsing (musicImmersiveHeaderRenderer or musicVisualHeaderRenderer)
    final header = data['header'];
    String artistName = 'Artist';
    String heroImageUrl = '';
    String? subscriberCountText;
    String? monthlyListenerCount;

    if (header != null) {
      final immersive = header['musicImmersiveHeaderRenderer'];
      final visual = header['musicVisualHeaderRenderer'];
      final activeHeader = immersive ?? visual;

      if (activeHeader != null) {
        final titleRuns = activeHeader['title']?['runs'] as List?;
        if (titleRuns != null && titleRuns.isNotEmpty) {
          artistName = titleRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
        }

        // Hero Image
        final thumbMap = immersive?['thumbnail'] ?? visual?['foregroundThumbnail'] ?? visual?['thumbnail'];
        final thumbs = thumbMap?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List?;
        if (thumbs != null && thumbs.isNotEmpty) {
          heroImageUrl = thumbs.last['url']?.toString() ?? '';
          if (heroImageUrl.contains('lh3.googleusercontent.com')) {
            heroImageUrl = heroImageUrl.replaceAll(RegExp(r'=w\d+-h\d+'), '=w1200-h800');
          }
        }

        // Subscriber Count
        final subBtn2 = immersive?['subscriptionButton2']?['subscribeButtonRenderer'];
        final subBtn1 = immersive?['subscriptionButton']?['subscribeButtonRenderer'];
        final subRuns = (subBtn2?['subscriberCountWithSubscribeText']?['runs'] ??
            subBtn1?['longSubscriberCountText']?['runs'] ??
            subBtn1?['shortSubscriberCountText']?['runs']) as List?;
        if (subRuns != null && subRuns.isNotEmpty) {
          final raw = subRuns.first['text']?.toString() ?? '';
          subscriberCountText = raw.contains('subscribers') ? raw : '$raw subscribers';
        }

        // Monthly Listeners
        final listenerRuns = immersive?['monthlyListenerCount']?['runs'] as List?;
        if (listenerRuns != null && listenerRuns.isNotEmpty) {
          final raw = listenerRuns.first['text']?.toString() ?? '';
          monthlyListenerCount = raw.contains('listeners') ? raw : '$raw monthly listeners';
        }
      }
    }

    // 2. Editorial Description ("About the artist")
    String? description;
    final descShelves = _collectRenderers(data, 'musicDescriptionShelfRenderer');
    if (descShelves.isNotEmpty) {
      final descRuns = descShelves.first['description']?['runs'] as List?;
      if (descRuns != null && descRuns.isNotEmpty) {
        description = descRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
      }
    }
    if (description == null && header != null) {
      final hdrDesc = header['musicImmersiveHeaderRenderer']?['description']?['runs'] as List?;
      if (hdrDesc != null && hdrDesc.isNotEmpty) {
        description = hdrDesc.map((r) => r['text']?.toString() ?? '').join('').trim();
      }
    }

    // 3. Top Songs
    final topSongs = <Track>[];
    String? moreSongsBrowseId;
    final shelfRenderers = _collectRenderers(data, 'musicShelfRenderer');
    if (shelfRenderers.isNotEmpty) {
      final firstShelf = shelfRenderers.first;
      final contents = firstShelf['contents'] as List?;
      if (contents != null) {
        for (final item in contents) {
          final renderer = item['musicResponsiveListItemRenderer'];
          if (renderer != null) {
            final track = _parseTrackFromRenderer(renderer);
            if (track != null) topSongs.add(track);
          }
        }
      }

      // BitChord YtMusicRepository.artistPage parity:
      // Landing page only lists ~5 songs, so linked "Top songs" playlist is fetched
      final titleRuns = firstShelf['title']?['runs'] as List?;
      if (titleRuns != null && titleRuns.isNotEmpty) {
        moreSongsBrowseId = titleRuns.first['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
      }
      moreSongsBrowseId ??= firstShelf['bottomEndpoint']?['browseEndpoint']?['browseId']?.toString();
    }

    // 4. Horizontal Shelves & Carousels
    final shelves = <DetailShelf>[];
    final carouselRenderers = _collectRenderers(data, 'musicCarouselShelfRenderer');
    for (final carousel in carouselRenderers) {
      final carouselHeader = carousel['header']?['musicCarouselShelfBasicHeaderRenderer'];
      final titleRuns = carouselHeader?['title']?['runs'] as List?;
      final shelfTitle = titleRuns?.map((r) => r['text']?.toString() ?? '').join('').trim() ?? '';
      if (shelfTitle.isEmpty || RegExp(r'\bvideos?\b', caseSensitive: false).hasMatch(shelfTitle)) {
        continue;
      }

      final contents = carousel['contents'] as List?;
      if (contents == null || contents.isEmpty) continue;

      final shelfItems = <DetailShelfItem>[];
      for (final item in contents) {
        final renderer = item['musicTwoRowItemRenderer'];
        if (renderer == null) continue;

        final browseId = renderer['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
        if (browseId == null || browseId.isEmpty) continue;

        final itemTitle = (renderer['title']?['runs'] as List?)
                ?.map((r) => r['text']?.toString() ?? '')
                .join('')
                .trim() ??
            '';
        final subRuns = renderer['subtitle']?['runs'] as List?;
        final itemSubtitle = subRuns
                ?.map((r) => r['text']?.toString() ?? '')
                .where((s) => s.trim().isNotEmpty && s.trim() != '•')
                .join(' • ') ??
            '';

        final thumbs = renderer['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List?;
        String itemImage = thumbs?.last['url']?.toString() ?? '';
        if (itemImage.contains('lh3.googleusercontent.com')) {
          itemImage = itemImage.replaceAll(RegExp(r'=w\d+-h\d+'), '=w500-h500');
        }

        String itemType = 'album';
        final lowerShelf = shelfTitle.toLowerCase();
        if (lowerShelf.contains('album')) {
          itemType = 'album';
        } else if (lowerShelf.contains('single') || lowerShelf.contains('ep')) {
          itemType = 'single';
        } else if (lowerShelf.contains('feature') || lowerShelf.contains('playlist')) {
          itemType = 'playlist';
        } else if (lowerShelf.contains('fan') || lowerShelf.contains('like') || lowerShelf.contains('artist')) {
          itemType = 'artist';
        }

        shelfItems.add(DetailShelfItem(
          title: itemTitle,
          subtitle: itemSubtitle,
          browseId: browseId,
          imageUrl: itemImage,
          type: itemType,
        ));
      }

      if (shelfItems.isNotEmpty) {
        shelves.add(DetailShelf(title: shelfTitle, items: shelfItems));
      }
    }

    return (
      ArtistDetailData(
        name: artistName,
        heroImageUrl: heroImageUrl,
        subscriberCountText: subscriberCountText,
        monthlyListenerCount: monthlyListenerCount,
        description: description,
        topSongs: topSongs,
        shelves: shelves,
      ),
      moreSongsBrowseId,
    );
  }

  /// Get full BitChord Album Page Data with title, artist, year, track count, cover, and editorial blurb
    /// The artist an album page's header names, read without touching the rest of
  /// the header parse.
  ///
  /// Both album paths browse the same `MPREb`/`OLAK` id and both hit the same
  /// problem: the page's rows do not name the artist, only its header does.
  /// Returns an empty name when the header offers nothing usable, which callers
  /// must treat as "no credit" rather than as an artist.
  (String, String?) _albumHeaderArtist(Map<String, dynamic> data) {
    final header = [
      ..._collectRenderers(data, 'musicResponsiveHeaderRenderer'),
      ..._collectRenderers(data, 'musicDetailHeaderRenderer'),
    ].firstOrNull;
    if (header == null) return ('', null);

    // Current header: the artist hangs off a strapline above the title.
    final strapline = header['straplineTextOne']?['runs'] as List?;
    if (strapline != null && strapline.isNotEmpty) {
      final run = strapline.first;
      final text = run['text']?.toString().trim() ?? '';
      if (text.isNotEmpty) {
        final browseId =
            run['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
        return (text, browseId);
      }
    }

    // Older header: packed into the subtitle, "Album • Artist • 2024". Prefer the
    // run that actually links to an artist page over the first run, which is the
    // word "Album".
    final subtitle = header['subtitle']?['runs'] as List?;
    if (subtitle != null && subtitle.isNotEmpty) {
      for (final run in subtitle) {
        final browseId =
            run['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
        final text = run['text']?.toString().trim() ?? '';
        if (browseId != null && browseId.startsWith('UC') && text.isNotEmpty) {
          return (text, browseId);
        }
      }
      final first = subtitle.first['text']?.toString().trim() ?? '';
      if (first.isNotEmpty) return (first, null);
    }

    return ('', null);
  }

  /// Kept for ten minutes. A failure answers an empty page and is not kept, nor
  /// is a page without songs.
  Future<AlbumDetailData> getAlbumPageData(String browseId) async {
    try {
      final key = _pageKey('album', browseId);
      final data = await _cachedBrowse<AlbumDetailData>(
        key,
        () => _fetchAlbumPage(browseId),
        ttl: _pageTtl,
        cache: _pageCache,
        maxEntries: _maxPages,
        keep: (page) =>
            page.tracks.isNotEmpty && key == _pageKey('album', browseId),
      );
      return AlbumDetailData(
        title: data.title,
        artistName: data.artistName,
        artistBrowseId: data.artistBrowseId,
        year: data.year,
        kind: data.kind,
        trackCount: data.trackCount,
        coverUrl: data.coverUrl,
        description: data.description,
        tracks: List.of(data.tracks),
        shelves: List.of(data.shelves),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: getAlbumPageData error: $e');
      return const AlbumDetailData(
        title: 'Album',
        artistName: '',
        coverUrl: '',
      );
    }
  }

  Future<AlbumDetailData> _fetchAlbumPage(String browseId) async {
    if (kDebugMode) {
      debugPrint('InnerTubeService: Getting full album page data for $browseId');
    }
    final response = await _postBrowse(browseId);
    if (response.statusCode != 200) {
      throw Exception('Album browse failed: ${response.statusCode}');
    }
    return compute(_parseAlbumPage,
        (response.bodyBytes, response.headers['content-type'], browseId));
  }

  static AlbumDetailData _parseAlbumPage((Uint8List, String?, String) answer) {
    final (bytes, contentType, browseId) = answer;
    final data = _decodeAnswer(bytes, contentType);

    // 1. Header parsing (musicResponsiveHeaderRenderer or musicDetailHeaderRenderer)
    final headerRenderers = [
      ..._collectRenderers(data, 'musicResponsiveHeaderRenderer'),
      ..._collectRenderers(data, 'musicDetailHeaderRenderer'),
    ];

    String title = 'Album';
    String artistName = '';
    String? artistBrowseId;
    String? year;
    String? kind;
    int? trackCount;
    String coverUrl = '';

    if (headerRenderers.isNotEmpty) {
      final header = headerRenderers.first;
      final titleRuns = header['title']?['runs'] as List?;
      if (titleRuns != null && titleRuns.isNotEmpty) {
        title = titleRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
      }

      final straplineRuns = header['straplineTextOne']?['runs'] as List?;
      if (straplineRuns != null && straplineRuns.isNotEmpty) {
        artistName = straplineRuns.first['text']?.toString() ?? '';
        artistBrowseId = straplineRuns.first['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
      }

      final subtitleRuns = header['subtitle']?['runs'] as List?;
      if (artistName.isEmpty && subtitleRuns != null && subtitleRuns.isNotEmpty) {
        for (final run in subtitleRuns) {
          final text = run['text']?.toString() ?? '';
          final bId = run['navigationEndpoint']?['browseEndpoint']?['browseId']?.toString();
          if (bId != null && bId.startsWith('UC')) {
            artistName = text;
            artistBrowseId = bId;
            break;
          }
        }
        if (artistName.isEmpty) artistName = subtitleRuns.first['text']?.toString() ?? '';
      }

      final allRuns = [
        if (subtitleRuns != null) ...subtitleRuns,
        if (header['secondSubtitle']?['runs'] != null) ...header['secondSubtitle']['runs'] as List,
      ];
      for (final run in allRuns) {
        final text = run['text']?.toString() ?? '';
        final match = RegExp(r'\b(19\d\d|20\d\d)\b').firstMatch(text);
        if (match != null) {
          year = match.group(1);
          break;
        }
      }
      for (final run in allRuns) {
        kind = releaseKindFrom(run['text']?.toString());
        if (kind != null) break;
      }

      final thumbs = _collectRenderers(header, 'musicThumbnailRenderer').firstOrNull?['thumbnail']?['thumbnails'] as List?;
      if (thumbs != null && thumbs.isNotEmpty) {
        coverUrl = thumbs.last['url']?.toString() ?? '';
        if (coverUrl.contains('lh3.googleusercontent.com')) {
          coverUrl = coverUrl.replaceAll(RegExp(r'=w\d+-h\d+'), '=w800-h800');
        }
      }
    }

    // 2. Editorial Description ("About the album")
    String? description;
    final descShelves = _collectRenderers(data, 'musicDescriptionShelfRenderer');
    if (descShelves.isNotEmpty) {
      final descRuns = descShelves.first['description']?['runs'] as List?;
      if (descRuns != null && descRuns.isNotEmpty) {
        description = descRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
      }
    }
    if (description == null && headerRenderers.isNotEmpty) {
      final descRuns = headerRenderers.first['description']?['runs'] as List?;
      if (descRuns != null && descRuns.isNotEmpty) {
        description = descRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
      }
    }

    // 3. Tracks
    //
    // Each row is handed the header's artist as a last-resort credit: a
    // release's tracks do not name the artist individually, so without this
    // every row below the header read "Unknown Artist". Parsed after the
    // header on purpose - the credit has to exist before it can be passed.
    final tracks = <Track>[];
    final itemRenderers = _collectRenderers(data, 'musicResponsiveListItemRenderer');
    final seenIds = <String>{};
    for (final renderer in itemRenderers) {
      final track = _parseTrackFromRenderer(renderer,
          fallbackArtist: artistName);
      if (track != null && seenIds.add(track.id)) {
        // A row on an album page has no picture of its own: it is the album's.
        tracks.add(track.albumArtUrl.isEmpty
            ? track.copyWith(albumArtUrl: coverUrl)
            : track);
      }
    }

    trackCount = tracks.length;

    return AlbumDetailData(
      title: title,
      artistName: artistName,
      artistBrowseId: artistBrowseId,
      year: year,
      kind: kind,
      trackCount: trackCount,
      coverUrl: coverUrl,
      description: description,
      tracks: tracks,
      // More by the artist / You might also like / Other versions.
      shelves: parseDetailShelves(data, selfBrowseId: browseId, selfTitle: title),
    );
  }

  /// Get full BitChord Playlist Page Data with title, curator, views, collage/cover, and tracks
  Future<PlaylistDetailData> getPlaylistPageData(String browseId) async {
    try {
      final String resolvedBrowseId;
      if (browseId.startsWith('VL')) {
        resolvedBrowseId = browseId;
      } else if (browseId.startsWith('PL') || browseId.startsWith('RDCLAK')) {
        resolvedBrowseId = 'VL$browseId';
      } else {
        resolvedBrowseId = browseId;
      }

      if (kDebugMode) {
        debugPrint('InnerTubeService: Getting full playlist page data for $resolvedBrowseId');
      }

      final body = jsonEncode({
        'context': _buildContext(),
        'browseId': resolvedBrowseId,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Playlist browse failed: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);

      // 1. Header parsing
      final headerRenderers = [
        ..._collectRenderers(data, 'musicResponsiveHeaderRenderer'),
        ..._collectRenderers(data, 'musicDetailHeaderRenderer'),
      ];

      String title = 'Playlist';
      String curatorName = 'YouTube Music';
      String? viewsText;
      String coverUrl = '';
      String? description;

      if (headerRenderers.isNotEmpty) {
        final header = headerRenderers.first;
        final titleRuns = header['title']?['runs'] as List?;
        if (titleRuns != null && titleRuns.isNotEmpty) {
          title = titleRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
        }

        final straplineRuns = header['straplineTextOne']?['runs'] as List?;
        if (straplineRuns != null && straplineRuns.isNotEmpty) {
          curatorName = straplineRuns.first['text']?.toString() ?? 'YouTube Music';
        }

        final subtitleRuns = header['subtitle']?['runs'] as List?;
        if (subtitleRuns != null && subtitleRuns.isNotEmpty) {
          for (final run in subtitleRuns) {
            final text = run['text']?.toString() ?? '';
            if (RegExp(r'\b\d+(?:\.\d+)?[KM]?\s+views\b', caseSensitive: false).hasMatch(text)) {
              viewsText = text;
              break;
            }
          }
        }

        final thumbs = _collectRenderers(header, 'musicThumbnailRenderer').firstOrNull?['thumbnail']?['thumbnails'] as List?;
        if (thumbs != null && thumbs.isNotEmpty) {
          coverUrl = thumbs.last['url']?.toString() ?? '';
        }

        final descRuns = header['description']?['runs'] as List?;
        if (descRuns != null && descRuns.isNotEmpty) {
          description = descRuns.map((r) => r['text']?.toString() ?? '').join('').trim();
        }
      }

      // 2. Tracks from playlist shelf
      final tracks = <Track>[];
      final itemRenderers = _collectRenderers(data, 'musicResponsiveListItemRenderer');
      final seenIds = <String>{};
      for (final renderer in itemRenderers) {
        final track = _parseTrackFromRenderer(renderer);
        if (track != null && seenIds.add(track.id)) {
          tracks.add(track);
        }
      }

      // 3. Collage thumbnails (if playlist has multiple tracks)
      List<String>? collageThumbnails;
      final uniqueArtworks = tracks
          .map((t) => t.albumArt)
          .where((art) => art.isNotEmpty)
          .toSet()
          .take(4)
          .toList();
      if (uniqueArtworks.length >= 4) {
        collageThumbnails = uniqueArtworks;
      }

      return PlaylistDetailData(
        title: title,
        curatorName: curatorName,
        viewsText: viewsText,
        trackCount: tracks.length,
        coverUrl: coverUrl,
        collageThumbnails: collageThumbnails,
        description: description,
        tracks: tracks,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('InnerTubeService: getPlaylistPageData error: $e');
      return const PlaylistDetailData(
        title: 'Playlist',
        curatorName: 'YouTube Music',
        coverUrl: '',
      );
    }
  }

  Album? _parseAlbumFromRenderer(Map<String, dynamic> renderer) {
    try {
      final navEndpoint = renderer['navigationEndpoint'];
      final browseId = navEndpoint?['browseEndpoint']?['browseId'];
      if (browseId == null) return null;

      final title = renderer['title']?['runs']?[0]?['text'] ?? 'Unknown Album';
      final subtitleRuns = renderer['subtitle']?['runs'] as List?;
      String artist = '';
      if (subtitleRuns != null && subtitleRuns.isNotEmpty) {
        artist = subtitleRuns[0]['text'] ?? '';
      }

      String? thumbnail;
      final thumbnails = renderer['thumbnailRenderer']
          ?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List?;
      if (thumbnails != null && thumbnails.isNotEmpty) {
        thumbnail = thumbnails.last['url'];
      }

      return Album(
        id: browseId,
        name: title,
        artistName: artist,
        imageUrl: thumbnail ?? '',
        tracks: [],
      );
    } catch (e) {
      return null;
    }
  }

  /// Get Playlist Details
  Future<List<Track>> getPlaylistDetails(String browseId) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Getting playlist details for $browseId');
      }
      // Ensure browseId starts with VL if needed? Usually passing ID directly works.

      final String resolvedBrowseId;
      if (browseId.startsWith('VL')) {
        resolvedBrowseId = browseId;
      } else if (browseId.startsWith('PL') || browseId.startsWith('RDCLAK')) {
        resolvedBrowseId = 'VL$browseId';
      } else {
        resolvedBrowseId = browseId;
      }

      final response = await _postBrowse(resolvedBrowseId);

      if (response.statusCode != 200) {
        throw Exception('Playlist browse failed: ${response.statusCode}');
      }

      return await compute(_parsePlaylistSongs,
          (response.bodyBytes, response.headers['content-type']));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Playlist details error: $e');
      }
      return [];
    }
  }

  static List<Track> _parsePlaylistSongs((Uint8List, String?) answer) {
    return _playlistRows(_decodeAnswer(answer.$1, answer.$2));
  }

  static List<Track> _playlistRows(dynamic data) {
    final tracks = <Track>[];

    // Playlist structure:
    // contents -> twoColumnBrowseResultsRenderer -> secondaryContents -> sectionListRenderer -> contents -> musicPlaylistShelfRenderer
    // OR singleColumn...

    final secondaryContents = data['contents']
            ?['twoColumnBrowseResultsRenderer']?['secondaryContents']
        ?['sectionListRenderer']?['contents'];

    if (secondaryContents != null) {
      for (final section in secondaryContents) {
        final shelf = section['musicPlaylistShelfRenderer'];
        if (shelf != null) {
          final contents = shelf['contents'] as List?;
          if (contents != null) {
            for (final item in contents) {
              final renderer = item['musicResponsiveListItemRenderer'];
              if (renderer != null) {
                final track = _parseTrackFromRenderer(renderer);
                if (track != null) tracks.add(track);
              }
            }
          }
        }
      }
    }

    // Fallback for SingleColumn (official YouTube chart playlists, user playlists)
    if (tracks.isEmpty) {
      return _songsFromAllShelves(data, 100);
    }

    return tracks;
  }

  /// Get Album Tracks (for browsing from artist detail screen)
  /// Album browseIds typically start with 'MPREb_' for music albums
  Future<List<Track>> getAlbumTracks(String browseId) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Getting album tracks for $browseId');
      }

      final body = jsonEncode({
        'context': _buildContext(),
        'browseId': browseId,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Album browse failed: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final tracks = <Track>[];

      // Album Structure:
      // contents -> twoColumnBrowseResultsRenderer -> secondaryContents ->
      //   sectionListRenderer -> contents -> musicShelfRenderer -> contents
      // OR singleColumnBrowseResultsRenderer for some albums

      // Try twoColumn first (standard album layout)
      final secondaryContents = data['contents']
              ?['twoColumnBrowseResultsRenderer']?['secondaryContents']
          ?['sectionListRenderer']?['contents'];

      // The album's own header names the artist; its rows do not. Read it once
      // so both layouts below can fall back to it, exactly as the rich page path
      // does - without it this loader yields a track list that is entirely
      // "Unknown Artist" beneath a header that knows better.
      final (headerArtist, _) = _albumHeaderArtist(data);

      if (secondaryContents != null) {
        for (final section in secondaryContents) {
          final shelf = section['musicShelfRenderer'];
          if (shelf != null) {
            final contents = shelf['contents'] as List?;
            if (contents != null) {
              for (final item in contents) {
                final renderer = item['musicResponsiveListItemRenderer'];
                if (renderer != null) {
                  final track = _parseTrackFromRenderer(renderer,
                      fallbackArtist: headerArtist);
                  if (track != null) tracks.add(track);
                }
              }
            }
          }
        }
      }

      // Fallback: Try singleColumn (for some album formats)
      if (tracks.isEmpty) {
        final tabs =
            data['contents']?['singleColumnBrowseResultsRenderer']?['tabs'];
        if (tabs != null && (tabs as List).isNotEmpty) {
          final sections = tabs[0]?['tabRenderer']?['content']
              ?['sectionListRenderer']?['contents'] as List?;
          if (sections != null) {
            for (final section in sections) {
              final shelf = section['musicShelfRenderer'];
              if (shelf != null) {
                final contents = shelf['contents'] as List?;
                if (contents != null) {
                  for (final item in contents) {
                    final renderer = item['musicResponsiveListItemRenderer'];
                    if (renderer != null) {
                      final track = _parseTrackFromRenderer(renderer,
                          fallbackArtist: headerArtist);
                      if (track != null) tracks.add(track);
                    }
                  }
                }
              }
            }
          }
        }
      }

      if (kDebugMode) {
        debugPrint('InnerTubeService: Found ${tracks.length} tracks in album');
      }
      return tracks;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Album tracks error: $e');
      }
      return [];
    }
  }

  /// [allowBrowseIds] - when true, allows UC/VL/PL IDs (for artist/playlist search)
  static Track? _parseTrackFromTwoRowRenderer(Map<String, dynamic> renderer,
      {bool allowBrowseIds = false}) {
    try {
      // Get video ID or Browse ID
      final navEndpoint = renderer['navigationEndpoint'];
      final videoId = navEndpoint?['watchEndpoint']?['videoId'] ??
          navEndpoint?['browseEndpoint']?['browseId'];

      if (videoId == null) return null;

      // Title
      final title = renderer['title']?['runs']?[0]?['text'] ?? 'Unknown';

      // Subtitle (artist/metadata)
      String artist = 'Unknown Artist';
      String album = '';

      final subtitleRuns = renderer['subtitle']?['runs'] as List?;
      if (subtitleRuns != null && subtitleRuns.isNotEmpty) {
        // Check if this is an Artist or Playlist card based on subtitle text or ID
        final firstRun = subtitleRuns[0]['text'];
        final isArtist = firstRun == 'Artist' || (videoId.startsWith('UC'));
        final isPlaylist = firstRun == 'Playlist' ||
            (videoId.startsWith('VL') ||
                videoId.startsWith('PL') ||
                videoId.startsWith('OLAK'));

        // Skip non-playable items ONLY when NOT in browse mode
        // Artists and Playlists need to be navigated to, not played directly
        if (!allowBrowseIds && (isArtist || isPlaylist)) {
          if (kDebugMode) {
            debugPrint(
                'InnerTubeService: Skipping non-playable item: $title (ID: $videoId)');
          }
          return null;
        }

        // Normal Song or browse mode: extract clean artist and album
        final extracted = _extractCreditsFromRuns(subtitleRuns, trackTitle: title);
        if (extracted.artist.isNotEmpty) artist = extracted.artist;
        if (extracted.album.isNotEmpty) album = extracted.album;
      }

      // Thumbnail
      String? thumbnail;
      final thumbnails = renderer['thumbnailRenderer']
          ?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List?;
      if (thumbnails != null && thumbnails.isNotEmpty) {
        thumbnail = thumbnails.last['url'];
      }

      final rawTrack = Track(
        id: videoId,
        trackName: title,
        artistName: artist,
        albumName: album,
        albumArt: thumbnail ?? '',
        previewUrl: '',
        source: 'youtube',
        videoType: videoTypeOf(navEndpoint) ??
            videoTypeOf(renderer['thumbnailOverlay']
                        ?['musicItemThumbnailOverlayRenderer']?['content']
                    ?['musicPlayButtonRenderer']?['playNavigationEndpoint']),
        artistChannel: artistChannelOf(subtitleRuns),
        durationMs: songLengthMs(renderer['subtitle']),
        albumId: releaseLink(subtitleRuns),
      );

      return TrackMetadataEnricher.sanitizeTrack(rawTrack);
    } catch (e) {
      return null;
    }
  }

  /// Get YouTube Music transcript (for lyrics)
  Future<String?> getTranscript(String videoId) async {
    try {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Getting transcript for $videoId');
      }

      // Encode the params properly
      final params = base64Encode(utf8.encode('\n\x0b$videoId'));

      final body = jsonEncode({
        'context': _buildContext(),
        'params': params,
      });

      final response = await _httpClient.post(
        Uri.parse(
            '$_apiUrl/get_transcript?key=AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX3&prettyPrint=false'),
        headers: _buildHeaders(),
        body: body,
      );

      if (response.statusCode != 200) {
        return null;
      }

      final data = jsonDecode(response.body);
      return _parseTranscript(data);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Transcript error: $e');
      }
      return null;
    }
  }

  /// Parse transcript response into LRC format
  String? _parseTranscript(Map<String, dynamic> data) {
    try {
      final cueGroups = data['actions']?[0]?['updateEngagementPanelAction']
              ?['content']?['transcriptRenderer']?['body']
          ?['transcriptBodyRenderer']?['cueGroups'] as List?;

      if (cueGroups == null || cueGroups.isEmpty) return null;

      final buffer = StringBuffer();

      for (final group in cueGroups) {
        final cue = group['transcriptCueGroupRenderer']?['cues']?[0]
            ?['transcriptCueRenderer'];
        if (cue == null) continue;

        // YouTube sends the offset as a numeric STRING ("12340"), which a bare
        // `as int?` throws on - so the whole transcript was lost to the catch
        // below. A cue with no readable offset cannot be placed; skip it.
        final startMs = _transcriptMs(cue['startOffsetMs']);
        if (startMs == null) continue;
        final text = _transcriptCueText(cue['cue']).replaceAll('♪', '').trim();

        if (text.isEmpty) continue;

        // Convert to LRC format [mm:ss.xxx]
        final minutes = startMs ~/ 60000;
        final seconds = (startMs ~/ 1000) % 60;
        final millis = startMs % 1000;

        buffer.writeln(
            '[${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.${millis.toString().padLeft(3, '0')}]$text');
      }

      final result = buffer.toString().trim();
      return result.isEmpty ? null : result;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Transcript parse error: $e');
      }
      return null;
    }
  }

  /// A transcript offset, whether YouTube sent a number or a numeric string.
  static int? _transcriptMs(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) {
      final text = value.trim();
      return int.tryParse(text) ?? double.tryParse(text)?.toInt();
    }
    return null;
  }

  /// The text of a transcript cue: `simpleText`, or the `runs[].text` joined.
  static String _transcriptCueText(Object? cue) {
    if (cue is! Map) return '';
    final simple = cue['simpleText'];
    if (simple is String) return simple;
    final runs = cue['runs'];
    if (runs is List) {
      return runs
          .map((run) => run is Map && run['text'] is String ? run['text'] : '')
          .join();
    }
    return '';
  }

  @visibleForTesting
  String? parseTranscriptForTest(Map<String, dynamic> data) =>
      _parseTranscript(data);

  /// Get suggestions/recommendations for a track. Feeds AutoPlay with
  /// YouTube Music's official "RDAMVM" radio mix.
  Future<List<Track>> getSuggestions(String videoId, {int limit = 15}) async {
    return getRadioTracks(videoId, limit: limit);
  }

  /// What YouTube Music would play on after [videoId]. Feeds AutoPlay; the
  /// seed track itself comes back first, followed by curated similar tracks.
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) async {
    try {
      final body = jsonEncode({
        'context': _buildContext(clientType: YouTubeClientType.webRemix),
        'videoId': videoId,
        'playlistId': 'RDAMVM$videoId',
        'isAudioOnly': true,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/next?prettyPrint=false'),
        headers: _buildHeaders(clientType: YouTubeClientType.webRemix),
        body: body,
      );

      if (response.statusCode != 200) {
        throw Exception('Next failed: ${response.statusCode}');
      }

      return await compute(_parseMix, (response.bodyBytes, limit));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Suggestions error: $e');
      }
      return [];
    }
  }

  /// Resolves the authoritative artist and album metadata for a track from its
  /// watch queue entry (matching BitChord's `trackLinks`).
  Future<Track?> fetchTrackLinks(String videoId) async {
    try {
      final body = jsonEncode({
        'context': _buildContext(clientType: YouTubeClientType.webRemix),
        'videoId': videoId,
        'playlistId': 'RDAMVM$videoId',
        'isAudioOnly': true,
      });

      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/next?prettyPrint=false'),
        headers: _buildHeaders(clientType: YouTubeClientType.webRemix),
        body: body,
      );

      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      final renderers = _collectRenderers(data, 'playlistPanelVideoRenderer');
      if (renderers.isEmpty) return null;

      final match = renderers.firstWhere(
        (r) => r['videoId'] == videoId,
        orElse: () => renderers.first,
      );

      return _parsePlaylistPanelVideoRenderer(match);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: fetchTrackLinks error: $e');
      }
      return null;
    }
  }

  /// The songs of a mix or other automatic playlist ("RD..." ids).
  Future<List<Track>> getMixTracks(String playlistId, {int limit = 40}) async {
    final response = await _httpClient.post(
      Uri.parse('$_apiUrl/next?prettyPrint=false'),
      headers: _buildHeaders(),
      body: jsonEncode({
        'context': _buildContext(),
        'playlistId': playlistId,
        'isAudioOnly': true,
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Mix failed: ${response.statusCode}');
    }
    return compute(_parseMix, (response.bodyBytes, limit));
  }

  static List<Track> _parseMix((Uint8List, int) answer) {
    return _parseNextResults(jsonDecode(utf8.decode(answer.$1)), answer.$2);
  }

  /// The signed-in home feed: the songs on its shelves and the account's own
  /// mixes, the first page and the one after it.
  Future<AccountHome> getAccountHome() async {
    final first = await browseJson('FEmusic_home');
    final songs = <Track>[];
    final mixes = <String>{};
    void read(Map<String, dynamic> page) {
      final home = parseAccountHome(page);
      songs.addAll(home.songs);
      mixes.addAll(home.mixIds);
    }

    read(first);
    final token = _collectRenderers(first, 'nextContinuationData')
        .firstOrNull?['continuation'];
    if (token is String && token.isNotEmpty) {
      try {
        read(await browseContinuationJson(token));
      } catch (_) {} // the first page is enough to go on with
    }
    return AccountHome(songs: songs, mixIds: mixes.toList());
  }

  /// Every song card and personal mix anywhere in a page of the home feed.
  @visibleForTesting
  AccountHome parseAccountHome(Map<String, dynamic> data) {
    final songs = <Track>[];
    final seen = <String>{};
    final mixes = <String>{};
    void addSong(Track? track) {
      if (track != null && track.id.length == 11 && seen.add(track.id)) {
        songs.add(track);
      }
    }

    void addMix(dynamic id) {
      if (id is! String) return;
      final list = id.startsWith('VL') ? id.substring(2) : id;
      // RDCLAK is an editorial playlist, RDAMVM one song's radio.
      if (list.startsWith('RD') &&
          !list.startsWith('RDCLAK') &&
          !list.startsWith('RDAMVM')) {
        mixes.add(list);
      }
    }

    void walk(dynamic node) {
      if (node is List) {
        node.forEach(walk);
        return;
      }
      if (node is! Map<String, dynamic>) return;
      final row = node['musicResponsiveListItemRenderer'];
      if (row is Map<String, dynamic>) {
        addSong(_parseTrackFromRenderer(row));
        return;
      }
      final card = node['musicTwoRowItemRenderer'];
      if (card is Map<String, dynamic>) {
        final nav = card['navigationEndpoint'];
        if (nav?['watchEndpoint']?['videoId'] != null) {
          addSong(_parseTrackFromTwoRowRenderer(card));
        } else {
          addMix(nav?['watchPlaylistEndpoint']?['playlistId']);
          addMix(nav?['browseEndpoint']?['browseId']);
        }
        return;
      }
      node.values.forEach(walk);
    }

    walk(data);
    return AccountHome(songs: songs, mixIds: mixes.toList());
  }

  @visibleForTesting
  Track? parsePanelRendererForTest(Map<String, dynamic> renderer) =>
      _parsePlaylistPanelVideoRenderer(renderer);

  @visibleForTesting
  Track? parseTwoRowRendererForTest(Map<String, dynamic> renderer) =>
      _parseTrackFromTwoRowRenderer(renderer);

  /// Parses watch queue entries from [data] using recursive renderer scanning.
  static List<Track> _parseNextResults(Map<String, dynamic> data, int limit) {
    final tracks = <Track>[];
    final seenIds = <String>{};

    try {
      final renderers = _collectRenderers(data, 'playlistPanelVideoRenderer');
      for (final renderer in renderers) {
        if (tracks.length >= limit) break;
        final track = _parsePlaylistPanelVideoRenderer(renderer);
        if (track != null && seenIds.add(track.id)) {
          tracks.add(track);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('InnerTubeService: Next parse error: $e');
      }
    }

    return tracks;
  }

  /// Parses a single `playlistPanelVideoRenderer` into a clean [Track].
  static Track? _parsePlaylistPanelVideoRenderer(Map<String, dynamic> renderer) {
    final videoId = renderer['videoId']?.toString();
    if (videoId == null || videoId.isEmpty) return null;

    final title = (renderer['title']?['runs'] as List?)
            ?.map((r) => r['text']?.toString() ?? '')
            .join('')
            .trim() ??
        'Unknown';
    if (title.isEmpty) return null;

    final bylineRuns = (renderer['longBylineText']?['runs'] ??
        renderer['shortBylineText']?['runs']) as List?;

    String artist = 'Unknown Artist';
    String album = '';

    if (bylineRuns != null && bylineRuns.isNotEmpty) {
      final extracted = _extractCreditsFromRuns(bylineRuns, trackTitle: title);
      if (extracted.artist.isNotEmpty) artist = extracted.artist;
      if (extracted.album.isNotEmpty) album = extracted.album;
    }

    String? thumbnail;
    final thumbnails = renderer['thumbnail']?['thumbnails'] as List?;
    if (thumbnails != null && thumbnails.isNotEmpty) {
      thumbnail = thumbnails.last['url']?.toString();
      if (thumbnail != null && thumbnail.contains('lh3.googleusercontent.com')) {
        thumbnail = thumbnail.replaceAll(RegExp(r'=w\d+-h\d+'), '=w500-h500');
      }
    }

    final durationText = (renderer['lengthText']?['runs'] as List?)
        ?.firstOrNull?['text']
        ?.toString();
    final durationMs = durationText != null ? _parseDuration(durationText) : null;

    final rawTrack = Track(
      id: videoId,
      trackName: title,
      artistName: artist,
      albumName: album,
      albumArt: thumbnail ?? '',
      previewUrl: '',
      source: 'youtube',
      durationMs: durationMs,
      videoType: videoTypeOf(renderer['navigationEndpoint']),
      artistChannel: artistChannelOf(bylineRuns),
      albumId: releaseLink(bylineRuns),
    );

    return TrackMetadataEnricher.sanitizeTrack(rawTrack);
  }

  /// Recursively walks [root] collecting all maps matching [rendererName].
  static List<Map<String, dynamic>> _collectRenderers(dynamic root, String rendererName) {
    final out = <Map<String, dynamic>>[];
    void walk(dynamic node) {
      if (node is Map<String, dynamic>) {
        final match = node[rendererName];
        if (match is Map<String, dynamic>) out.add(match);
        for (final val in node.values) {
          walk(val);
        }
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }
    walk(root);
    return out;
  }

  /// Extracts clean artist and album strings from run elements using
  /// browseEndpoints (when present) or delimiter separation, avoiding
  /// concatenating albums/song names into artist credits.
  static ({String artist, String album}) _extractCreditsFromRuns(
    List runs, {
    String? trackTitle,
  }) {
    final artistNames = <String>[];
    String? albumName;

    for (final run in runs) {
      if (run is! Map) continue;
      final text = run['text'];
      if (text is! String || text.trim().isEmpty) continue;
      final trimmed = text.trim();
      if (trimmed == '•' || trimmed == '·' || trimmed == '|' || _isMetadataRun(trimmed)) {
        continue;
      }

      final browse = run['navigationEndpoint']?['browseEndpoint'];
      if (browse is Map) {
        final pageType = browse['browseEndpointContextSupportedConfigs']
                ?['browseEndpointContextMusicConfig']?['pageType']
            ?.toString() ??
            '';
        final browseId = browse['browseId']?.toString() ?? '';

        if (pageType.contains('ARTIST') || browseId.startsWith('UC')) {
          if (!artistNames.contains(trimmed)) artistNames.add(trimmed);
          continue;
        }
        if (pageType.contains('ALBUM') ||
            browseId.startsWith('MPRE') ||
            browseId.startsWith('OLAK')) {
          albumName ??= trimmed;
          continue;
        }
      }
    }

    if (artistNames.isNotEmpty || albumName != null) {
      final sanitized = TrackMetadataEnricher.sanitize(
        title: trackTitle ?? '',
        artist: artistNames.join(', '),
        album: albumName ?? '',
      );
      return (artist: sanitized.artist, album: sanitized.album);
    }

    // Fallback when runs do not carry browse endpoints:
    // 1. Safely filter for maps with string 'text' (ignores null, int, etc.)
    final validRuns = runs
        .whereType<Map>()
        .where((r) => r['text'] != null && r['text'] is String)
        .toList();

    // 2. Partition runs by bullets ('•', '·', '|'):
    //    Section 0 = artists (which may contain '&' or ',' delimiters)
    //    Section 1+ = album or metadata
    final sections = <List<String>>[];
    var currentSection = <String>[];

    for (final r in validRuns) {
      final text = (r['text'] as String).trim();
      if (text == '•' || text == '·' || text == '|') {
        if (currentSection.isNotEmpty) {
          sections.add(currentSection);
          currentSection = [];
        }
      } else if (text.isNotEmpty && !_isMetadataRun(text)) {
        currentSection.add(text);
      }
    }
    if (currentSection.isNotEmpty) {
      sections.add(currentSection);
    }

    if (sections.isEmpty) {
      return (artist: '', album: '');
    }

    // Artist names from section 0 (skipping '&', ',', '/', 'feat.', 'ft.')
    final artistCandidates = sections[0]
        .where((t) =>
            t != '&' &&
            t != ',' &&
            t != '/' &&
            t.toLowerCase() != 'feat.' &&
            t.toLowerCase() != 'ft.')
        .where((t) {
          final lower = t.toLowerCase();
          return lower != 'song' && lower != 'video';
        })
        .where((t) => trackTitle == null || t.toLowerCase() != trackTitle.toLowerCase())
        .toList();

    final rawArtist = artistCandidates.join(', ');

    // Album name from remaining sections (if not generic label or metadata)
    String rawAlbum = '';
    if (sections.length > 1) {
      for (int i = 1; i < sections.length; i++) {
        final cand = sections[i]
            .where((t) => t != '&' && t != ',' && t != '/')
            .join(' ')
            .trim();
        final lower = cand.toLowerCase();
        if (lower != 'song' &&
            lower != 'video' &&
            lower != 'single' &&
            lower != 'ep' &&
            !_isMetadataRun(cand) &&
            (trackTitle == null || lower != trackTitle.toLowerCase())) {
          rawAlbum = cand;
          break;
        }
      }
    }

    if (rawArtist.isEmpty && rawAlbum.isEmpty) {
      return (artist: '', album: '');
    }

    final sanitized = TrackMetadataEnricher.sanitize(
      title: trackTitle ?? '',
      artist: rawArtist,
      album: rawAlbum,
    );
    return (artist: sanitized.artist, album: sanitized.album);
  }

  Future<List<Track>> getTrendingTracks({int limit = 20}) async {
    final country = PlatformDispatcher.instance.locale.countryCode;
    final chart = await _loadChartPage(country, null);
    return chart.preferred.take(limit).toList();
  }

  // The picker often exposes only videos. These are the public YouTube
  // Charts song playlists. Treat each id as a hint, not a guarantee.
  static const _songLists = {
    'ZZ': ('VLPL4fGSI1pDJn6puJdseH2Rt9sMvt9E2M4i', 'Global'),
    'IN': ('VLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw', 'India'),
    'US': ('VLPL4fGSI1pDJn6O1LS0XSdF3RyO0Rq_LDeI', 'United States'),
    'GB': ('VLPL4fGSI1pDJn6_f5P3MnzXg9l3GDfnSlXa', 'United Kingdom'),
  };

  Future<HomeCharts> getHomeChart({
    required String? country,
    List<String>? languages,
    bool includeCurrent = false,
  }) async {
    final wantCurrent =
        includeCurrent && languages == null && country != null && country != 'ZZ';
    // The home market needs the page for videos and languages; an outside
    // market needs it for Trending 20. Start both alongside the verified
    // song list. World (ZZ) normally costs one browse.
    final page = languages == null ? null : _chartPage(country, languages);
    final currentPage = wantCurrent ? _loadCurrentChart(country) : null;
    final hint = _songLists[country];
    final songs = hint == null ? const <Track>[] : await _verifiedSongs(hint);
    if (currentPage != null) {
      final loaded = await currentPage;
      if (songs.isNotEmpty) {
        return HomeCharts(current: loaded.current, songs: songs);
      }
      final fallback = await _chartLists(loaded.page,
          wantVideos: false, cachedCurrent: loaded.current);
      return HomeCharts(
        current: loaded.current,
        songs: fallback.songs,
        videos: fallback.videos,
      );
    }
    if (page == null && songs.isNotEmpty) return HomeCharts(songs: songs);
    final fallback = await (page ?? _chartPage(country, null));
    return HomeCharts(
      songs: songs.isEmpty ? fallback.songs : songs,
      videos: fallback.videos,
      languages: fallback.languages,
      manyLanguages: fallback.manyLanguages,
    );
  }

  Future<List<Track>> _verifiedSongs((String, String) hint) async {
    try {
      final context = _buildBrowseContext();
      context['client']['hl'] = 'en';
      final response = await _httpClient.post(
        Uri.parse('$_apiUrl/browse?prettyPrint=false'),
        headers: _buildHeaders(),
        body: jsonEncode({'context': context, 'browseId': hint.$1}),
      );
      if (response.statusCode == 200) {
        return await compute(_readSongs, (response.bodyBytes, hint.$2));
      }
    } catch (_) {} // A retired id or changed response falls back to Charts.
    return const [];
  }

  static List<Track> _readSongs((Uint8List, String) input) {
    final data = jsonDecode(utf8.decode(input.$1));
    final header = _collectRenderers(data, 'musicResponsiveHeaderRenderer').firstOrNull;
    final runs = header?['title']?['runs'] as List?;
    final title = runs?.map((r) => r['text']).join().trim();
    if (title != 'Top 100 Songs ${input.$2}') return const [];
    return _playlistRows(data).take(100).toList();
  }

  Future<({List<Track> current, _ChartPage? page})> _loadCurrentChart(
      String country) async {
    try {
      final page = await _fetchChartPage(country, null);
      return (current: await _chartPlaylist(page.current), page: page);
    } catch (_) {
      return (current: const <Track>[], page: null);
    }
  }

  Future<HomeCharts> _chartPage(String? country, List<String>? languages) async {
    try {
      return await _loadChartPage(country, languages);
    } catch (_) {
      return const HomeCharts();
    }
  }

  /// The country picker on Charts is independent of the browse client.
  /// ZZ is the worldwide chart. With no country, let the service choose.
  Future<HomeCharts> _loadChartPage(String? country, List<String>? languages) async {
    final page = await _fetchChartPage(country, languages);
    return _chartLists(page, wantVideos: languages != null);
  }

  Future<_ChartPage> _fetchChartPage(String? country, List<String>? languages) async {
    final context = _buildBrowseContext();
    // Match chart labels in one language, including the names in the
    // language picker. This only changes labels on the charts request.
    context['client']['hl'] = 'en';
    final response = await _httpClient.post(
      Uri.parse('$_apiUrl/browse?prettyPrint=false'),
      headers: _buildHeaders(),
      body: jsonEncode({
        'context': context,
        'browseId': 'FEmusic_charts',
        'params': 'ggMGCgQIgAQ%3D',
        if (country != null)
          'formData': {'selectedValues': [country]},
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Charts browse failed: ${response.statusCode}');
    }
    final page = await compute(
      _readChart,
      (
        response.bodyBytes,
        languages ?? const <String>[],
        country == 'ZZ',
        _songLists[country]?.$2.toLowerCase(),
      ),
    );
    if (country == null && page.country != null) {
      _detectedCountry = page.country;
    }
    return page;
  }

  Future<HomeCharts> _chartLists(
    _ChartPage? page, {
    required bool wantVideos,
    List<Track>? cachedCurrent,
  }) async {
    if (page == null) return const HomeCharts();
    final loadVideos = wantVideos || page.songs == null;
    final reuseCurrent =
        cachedCurrent != null && page.videos != null && page.videos == page.current;
    final lists = await Future.wait([
      _chartPlaylist(page.songs),
      if (!loadVideos)
        Future.value(const <Track>[])
      else if (reuseCurrent)
        Future.value(cachedCurrent)
      else
        _chartPlaylist(page.videos),
      for (final id in page.languages) _chartPlaylist(id),
    ]);
    return HomeCharts(
      songs: lists.first,
      videos: lists[1].isNotEmpty ? lists[1] : page.rows,
      languages: lists.skip(2).toList(),
      manyLanguages: page.manyLanguages,
    );
  }

  Future<List<Track>> _chartPlaylist(String? id) async {
    if (id == null) return const [];
    return compute(_chartSongs, await getPlaylistDetails(id));
  }

  static List<Track> _chartSongs(List<Track> rows) => rows
      .where(const MusicQualityFilter(requireCover: false).accepts)
      .take(100).toList();

  /// A raw carousel of videos may precede the actual ranked playlist.
  /// Never walk into unrelated shelves, menus or recommendations for filler.
  static _ChartPage _readChart((Uint8List, List<String>, bool, String?) input) {
    final data = jsonDecode(utf8.decode(input.$1));
    final tabs = data['contents']?['singleColumnBrowseResultsRenderer']?['tabs'];
    final sections = (tabs as List?)?.firstOrNull?['tabRenderer']?['content']
        ?['sectionListRenderer']?['contents'] as List? ?? const [];
    final songs = <Track>[];
    // Some responses ignore the picker and send the local page anyway.
    // Require worldwide evidence before granting the global fallback.
    final worldwide = RegExp(r'\b(global|worldwide)\b', caseSensitive: false);
    final selectedGlobal = _collectRenderers(data, 'musicMultiSelectMenuItemRenderer')
        .any((option) => option['selected'] == true &&
            (option['formItemEntityKey'] == 'ZZ' ||
             worldwide.hasMatch(option['title']?.toString() ?? '')));
    final detectedCountry = countryFromResponse(data);
    String? current, songList, videos;
    final languages = <String>{};
    var manyLanguages = false;
    var best = 0;
    final labels = input.$2.map((name) =>
        RegExp('\\b${RegExp.escape(name)}\\b', caseSensitive: false)).toList();
    final market = input.$4;
    for (final section in sections) {
      final shelf = section['musicCarouselShelfRenderer'] ?? section['musicShelfRenderer'];
      final items = shelf?['contents'];
      if (items is! List) continue;
      final globalShelf = selectedGlobal ||
          worldwide.hasMatch((shelf['header'] ?? shelf['title'] ?? '').toString());
      for (final item in items) {
        final card = item['musicTwoRowItemRenderer'];
        final row = item['musicResponsiveListItemRenderer'];
        final track = card != null
            ? _parseTrackFromTwoRowRenderer(card, allowBrowseIds: true)
            : row != null ? _parseTrackFromRenderer(row, allowBrowseIds: true) : null;
        if (track == null) continue;
        if (track.id.startsWith('VL')) {
          final title = track.trackName.toLowerCase();
          if (input.$3 && !globalShelf && !worldwide.hasMatch(title)) continue;
          // "Top Weekly Videos Tamil": only a market with several has these.
          if (title.startsWith('top weekly videos ')) manyLanguages = true;
          if (labels.any((label) => label.hasMatch(title)) &&
              title.startsWith('top ')) {
            languages.add(track.id);
            continue;
          }
          if (title.contains('top') && title.contains('song')) {
            songList ??= track.id;
            continue;
          }
          if (title.startsWith('trending 20') &&
              (market == null || title.contains(market))) {
            current ??= track.id;
          }
          final priority = title.startsWith('daily top music video') ? 3
              : title.contains('top') && title.contains('music video') ? 2
              : title.contains('trending') ? 1 : 0;
          if (priority > best) {
            best = priority;
            videos = track.id;
          }
        } else if ((!input.$3 || globalShelf) &&
            const MusicQualityFilter(requireCover: false).accepts(track)) {
          songs.add(track);
        }
      }
    }
    return (
      current: current,
      songs: songList,
      videos: videos,
      languages: languages.take(2).toList(),
      manyLanguages: manyLanguages,
      rows: songs,
      country: detectedCountry,
    );
  }

  void dispose() {
    _httpClient.close();
    _playerConnection.close();
  }

  /// Metadata-run detector shared by artist-run joins: durations ("3:44",
  /// "1:02:33") and engagement counts ("106M plays", "1.8B views") are
  /// never artists.
  static final RegExp _metadataDuration = RegExp(r'^\d{1,3}:\d{2}(:\d{2})?$');
  static final RegExp _metadataCount = RegExp(
      r'^[\d,.]+\s*[KMB]?\s*(plays?|views?|streams?|listeners?|monthly listeners?)$',
      caseSensitive: false);
  static bool _isMetadataRun(String text) =>
      _metadataDuration.hasMatch(text.trim()) ||
      _metadataCount.hasMatch(text.trim());

  /// Deep walk of a browse payload collecting ONLY real songs (11-char
  /// videoId, no browse-prefix ids) from every shelf, in source order.
  /// Used when the standard first-shelf parse yields nothing (charts that
  /// lead with music-video/playlist shelves).
  static List<Track> _songsFromAllShelves(Map<String, dynamic> data, int limit) {
    final tracks = <Track>[];
    final seen = <String>{};
    void walk(dynamic node) {
      if (tracks.length >= limit) return;
      if (node is List) {
        for (final child in node) {
          walk(child);
        }
        return;
      }
      if (node is! Map<String, dynamic>) return;
      final responsive = node['musicResponsiveListItemRenderer'];
      if (responsive is Map<String, dynamic>) {
        final track = _parseTrackFromRenderer(responsive);
        if (track != null &&
            track.id.length == 11 &&
            seen.add(track.id)) {
          tracks.add(track);
        }
        return;
      }
      node.values.forEach(walk);
    }

    walk(data);
    if (kDebugMode && tracks.isNotEmpty) {
      debugPrint(
          'InnerTubeService: charts deep-walk recovered ${tracks.length} songs');
    }
    return tracks;
  }
}

/// What the account's home feed offers Explore.
class AccountHome {
  const AccountHome({this.songs = const [], this.mixIds = const []});

  final List<Track> songs;

  /// Playlist ids of the personal mixes (Supermix, My Mix, Discover Mix, ...).
  final List<String> mixIds;
}

typedef _ChartPage = ({
  String? current,
  String? songs,
  String? videos,
  List<String> languages,
  bool manyLanguages,
  List<Track> rows,
  String? country,
});

class _CachedBrowseEntry {
  final Object? value;
  final DateTime timestamp;

  _CachedBrowseEntry(this.value) : timestamp = DateTime.now();

  bool isExpired(Duration duration) {
    return DateTime.now().difference(timestamp) > duration;
  }
}

/// Bounds every request made through it: a server that takes the call and says
/// nothing left the search spinner turning for ever.
/// The connection player requests are sent over. It is kept open between songs,
/// so the next one does not wait for a new one to be set up.
class _PlayerConnection extends _BoundedClient {
  _PlayerConnection._(this._http)
      : super(IOClient(_http), InnerTubeService._requestTimeout);
  factory _PlayerConnection() => _PlayerConnection._(
      HttpClient()..idleTimeout = const Duration(seconds: 60));

  final HttpClient _http;

  /// Closes it once what is still under way on it has been answered.
  void retire() => _http.close();
}

class _BoundedClient extends http.BaseClient {
  _BoundedClient(this._inner, this._limit);

  final http.Client _inner;
  final Duration _limit;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request).timeout(_limit);
    // Read here, under its own bound, so a server that stops half way cannot hang either.
    // (Every InnerTube caller reads the whole body anyway; Stream.timeout on it would never
    // finish under a widget test's clock.)
    final body = await response.stream.toBytes().timeout(_limit * 2);
    return http.StreamedResponse(
      http.ByteStream.fromBytes(body),
      response.statusCode,
      contentLength: body.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
