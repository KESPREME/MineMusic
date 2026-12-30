import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/desede_engine.dart';
import 'package:pointycastle/block/modes/ecb.dart';
import 'package:pointycastle/padded_block_cipher/padded_block_cipher_impl.dart';
import 'package:pointycastle/paddings/pkcs7.dart';

/// One matched song from the JioSaavn search API.
@immutable
class SaavnMatch {
  final String id;
  final String title;
  final String encryptedMediaUrl;
  final String imageUrl;
  final int? durationMs;

  const SaavnMatch({
    required this.id,
    required this.title,
    required this.encryptedMediaUrl,
    required this.imageUrl,
    this.durationMs,
  });
}

/// Client-side JioSaavn resolution.
///
/// Searches the public `jiosaavn.com/api.php` endpoint and decrypts
/// `encrypted_media_url` (DES-ECB, well-known public key) locally —
/// no third-party proxy instance required.
class SaavnService {
  SaavnService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Publicly documented Saavn media-URL decryption key (same constant used
  /// by every open-source Saavn client).
  static const String _desKey = '38346591';

  static const String _searchUrl = 'https://www.jiosaavn.com/api.php';
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  /// Decrypt a Saavn `encrypted_media_url` value.
  static String? decryptMediaUrl(String encrypted) {
    try {
      final cipher = _cipher(forEncryption: false);
      final out = cipher.process(Uint8List.fromList(base64.decode(encrypted)));
      return utf8.decode(out);
    } catch (e) {
      if (kDebugMode) debugPrint('SaavnService: decrypt failed: $e');
      return null;
    }
  }

  /// Inverse of [decryptMediaUrl]; exposed only for tests.
  @visibleForTesting
  static String encryptForTest(String plaintext) {
    final cipher = _cipher(forEncryption: true);
    return base64.encode(cipher.process(Uint8List.fromList(utf8.encode(
      plaintext,
    ))));
  }

  /// DES-ECB with PKCS7. pointycastle only ships 3DES, so the 8-byte Saavn
  /// key is fed twice (K1‖K1): EDE with K2==K1 collapses to plain single-DES
  /// — the exact scheme Saavn uses for `encrypted_media_url`.
  static PaddedBlockCipherImpl _cipher({required bool forEncryption}) {
    final cipher = PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(
      DESedeEngine(),
    ));
    final k = _keyBytes();
    final doubled = Uint8List(k.length * 2)
      ..setAll(0, k)
      ..setAll(k.length, k);
    cipher.init(
      forEncryption,
      PaddedBlockCipherParameters(KeyParameter(doubled), null),
    );
    return cipher;
  }

  static Uint8List _keyBytes() => Uint8List.fromList(utf8.encode(_desKey));

  /// Build the direct CDN URL at the requested bitrate (kbps).
  /// Saavn stores one file per bitrate; the suffix selects it.
  static String buildStreamUrl(String decryptedUrl, int kbps) {
    final suffix = '_$kbps';
    if (RegExp(r'_\d+\.mp4$').hasMatch(decryptedUrl)) {
      return decryptedUrl.replaceFirstMapped(
        RegExp(r'_\d+\.mp4$'),
        (_) => '$suffix.mp4',
      );
    }
    return decryptedUrl.replaceFirst('.mp4', '$suffix.mp4');
  }

  /// True when [candidateMs] is within ±3s of [targetMs].
  /// Null on either side never rejects.
  static bool isDurationWithinTolerance(int? targetMs, int? candidateMs) {
    if (targetMs == null || candidateMs == null) return true;
    return (targetMs - candidateMs).abs() <= 3000;
  }

  /// The first result of a `search.getResults` response that IS the song asked
  /// for: the same title, one of the same artists, and the same length. A
  /// cover, karaoke, remix, live or sped up version that was not asked for is
  /// refused, and so is anything doubtful: no match is better than the wrong
  /// song. Without a known length on both sides the song's first artist must be
  /// one of the result's.
  static SaavnMatch? parseBestMatch(
    Map<String, dynamic> response, {
    required String titleQuery,
    required String artistQuery,
    int? targetDurationMs,
  }) {
    final results = response['results'];
    if (results is! List || results.isEmpty) return null;

    final wantedTitle = comparableTitle(titleQuery);
    final wantedArtists = _askedArtists(artistQuery);
    if (wantedTitle.isEmpty || wantedArtists.isEmpty) return null;
    final wantedMarks = _versionMarks(titleQuery);

    for (final raw in results) {
      if (raw is! Map<String, dynamic>) continue;
      // The answer says `more_info`; it used to say `moreInfo`.
      final info = raw['more_info'] ?? raw['moreInfo'];
      if (info is! Map<String, dynamic>) continue;

      final encrypted = info['encrypted_media_url'];
      if (encrypted is! String || encrypted.isEmpty) continue;

      final title = _text(raw['title']) ?? _text(info['title']) ?? '';
      if (comparableTitle(title) != wantedTitle) continue;
      if (!wantedMarks.containsAll(_versionMarks(title))) continue;

      final artists = _resultArtists(raw, info);
      // A karaoke or tribute act, or such an album, under the same title.
      final about = [_text(info['album']) ?? '', ...artists].join(' | ');
      if (_imitation.hasMatch(_fold(about))) continue;

      final names = {for (final a in artists) _fold(a)}..remove('');
      final seconds = int.tryParse(info['duration']?.toString() ?? '');
      final duration =
          seconds == null || seconds <= 0 ? null : seconds * 1000;
      final timed = duration != null && targetDurationMs != null;
      if (timed && !isDurationWithinTolerance(targetDurationMs, duration)) {
        continue;
      }
      final artistMatches = timed
          ? wantedArtists.any(names.contains)
          : names.contains(wantedArtists.first);
      if (!artistMatches) continue;

      return SaavnMatch(
        id: raw['id']?.toString() ?? '',
        title: title,
        encryptedMediaUrl: encrypted,
        imageUrl: upgradeImageUrl(
            _text(raw['image']) ?? _text(info['image']) ?? ''),
        durationMs: duration,
      );
    }
    return null;
  }

  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? _unescape(value) : null;

  static List<String> _resultArtists(
      Map<String, dynamic> raw, Map<String, dynamic> info) {
    final names = <String>[];
    final map = info['artistMap'] ?? raw['artistMap'];
    if (map is Map<String, dynamic>) {
      final primary = map['primary_artists'];
      if (primary is List) {
        for (final a in primary) {
          final name = a is Map ? _text(a['name']) : null;
          if (name != null) names.add(name);
        }
      }
    }
    if (names.isEmpty) {
      final flat = _text(info['primary_artists']) ??
          _text(info['primaryArtists']) ??
          _text(info['singers']);
      if (flat != null) names.addAll(flat.split(','));
    }
    return names;
  }

  /// The asked artists, folded. A YouTube row can carry more than names
  /// ("A & B, Album, 3:45"): every part is a candidate, the whole string too
  /// (for "Simon & Garfunkel").
  static List<String> _askedArtists(String artist) {
    final parts = <String>[
      ...artist.split(RegExp(
          r'\s*(?:,|&|;|/|•|·|\||\bfeat\.?\s|\bft\.?\s|\s[x×]\s|\band\b)\s*',
          caseSensitive: false)),
      artist.split(',').first,
    ];
    return [
      for (final p in parts)
        if (_fold(p).isNotEmpty && !RegExp(r'^\d+ \d\d$').hasMatch(_fold(p)))
          _fold(p),
    ];
  }

  static final RegExp _featured = RegExp(
      r'[(\[]\s*(?:feat|ft|featuring|with)\b[^)\]]*[)\]]|\s(?:feat|ft)\.\s.*$',
      caseSensitive: false);
  static final RegExp _releaseNote = RegExp(
      r'[(\[]\s*(?:from\b|original\b|(?:\d{4}\s+)?remaster)[^)\]]*[)\]]'
      r'|\s[-–]\s*(?:from\b.*|(?:\d{4}\s+)?remaster(?:ed)?(?:\s+(?:\d{4}|version))*)$',
      caseSensitive: false);

  /// A title as compared: without who features, which release or remaster it
  /// is from, case, accents and punctuation.
  @visibleForTesting
  static String comparableTitle(String title) => _fold(_unescape(title)
      .replaceAll(_featured, ' ')
      .replaceAll(_releaseNote, ' '));

  static final RegExp _version = RegExp(
      r'\b(remix|mix|live|karaoke|cover|instrumental|sped up|speed up|slowed|'
      r'reverb|nightcore|acoustic|unplugged|lofi|lo fi|8d|tribute|reprise|'
      r'mashup)\b');
  static final RegExp _imitation = RegExp(r'\b(karaoke|tribute|cover version)\b');

  static Set<String> _versionMarks(String title) => {
        for (final m in _version.allMatches(_fold(_unescape(title)
            .replaceAll(_featured, ' '))))
          m.group(1)!,
      };

  static const Map<String, String> _accents = {
    'a': 'àáâãäåāăą',
    'c': 'çćĉċč',
    'd': 'ďđ',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįı',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŉ',
    'o': 'òóôõöøōŏő',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    't': 'ţťŧț',
    'u': 'ùúûüũūŭůűų',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  };
  static final Map<String, String> _plain = {
    for (final e in _accents.entries)
      for (final c in e.value.split('')) c: e.key,
  };

  /// Lower case, Latin accents off (other scripts keep their marks: they spell
  /// the word), everything but letters, marks and digits as one space.
  static String _fold(String text) {
    final out = StringBuffer();
    for (final c in text.toLowerCase().split('')) {
      out.write(_plain[c] ?? c);
    }
    return out
        .toString()
        .replaceAll(RegExp(r"['’]|[\u0300-\u036f]"), '')
        .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
        .replaceFirst(RegExp(r'^\s*the\s+'), '')
        .trim();
  }

  static String _unescape(String text) => text
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&amp;', '&');

  /// Saavn returns `50x50` thumbnails; swap to 500x500 for crisp artwork.
  static String upgradeImageUrl(String url) =>
      url.replaceFirst('_50x50', '_500x500');

  /// Resolve a direct 320kbps stream URL for [title]/[artist].
  /// [targetDurationMs] guards against wrong-song matches.
  Future<String?> resolveStreamUrl({
    required String title,
    required String artist,
    int? targetDurationMs,
    int kbps = 320,
  }) async {
    try {
      // artistName often carries subtitle junk: "Artist, Album, 3:45".
      // Sanitize: first comma segment only, strip duration tokens.
      final cleanArtist = artist
          .split(',')
          .first
          .trim()
          .replaceFirst(RegExp(r'\s*\d+:\d{2}\s*$'), '')
          .trim();
      final query = '$title $cleanArtist'.trim();
      final uri = Uri.parse(_searchUrl).replace(queryParameters: {
        '__call': 'search.getResults',
        'p': '1',
        'q': query,
        '_format': 'json',
        '_marker': '0',
        'api_version': '4',
        'ctx': 'android',
      });

      final response = await _client
          .get(uri, headers: {'User-Agent': _browserUa})
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) {
        if (kDebugMode) {
          debugPrint('SaavnService: search HTTP ${response.statusCode}');
        }
        return null;
      }

      final body = response.body;
      final decrypted = await Isolate.run(() {
        final data = jsonDecode(body) as Map<String, dynamic>;
        final match = parseBestMatch(
          data,
          titleQuery: title,
          artistQuery: artist,
          targetDurationMs: targetDurationMs,
        );
        if (match == null) return null;
        return decryptMediaUrl(match.encryptedMediaUrl);
      });

      if (decrypted == null || !decrypted.contains('saavncdn.com')) {
        if (kDebugMode) {
          debugPrint('SaavnService: decrypt/match failed for "$query"');
        }
        return null;
      }
      final url = buildStreamUrl(decrypted, kbps);
      if (kDebugMode) debugPrint('SaavnService: resolved "$query"');
      return url;
    } catch (e) {
      if (kDebugMode) debugPrint('SaavnService: resolveStreamUrl failed: $e');
      return null;
    }
  }

  void dispose() => _client.close();
}
