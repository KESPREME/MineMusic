// Finds an artist's photo, name logo and colours on Apple's public pages.
//
// Three requests, none of which carries anything of the listener's: a search
// for the name, the songs of each artist of that name, and the page of the one
// with the most songs the app knows.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show Uint8List, compute, debugPrint;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'artist_art.dart';
import 'artist_art_parser.dart';

/// Titles that artists who share a name are likely to share as well.
const Set<String> _everybodys = {'intro', 'outro', 'interlude', 'skit'};

const String _userAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/126.0 Mobile Safari/537.36';

typedef _Kept = ({DateTime at, ArtistArt? art, bool knewSongs});

class _TooLarge implements Exception {}

class ArtistArtService {
  ArtistArtService({
    http.Client? client,
    Future<Directory?> Function()? directory,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 8),
  })  : _client = client ?? http.Client(),
        _directory = directory ?? _cacheDirectory,
        _now = now ?? DateTime.now;

  /// The one the pages use; a test puts its own here.
  static ArtistArtService instance = ArtistArtService();

  final http.Client _client;
  final Future<Directory?> Function() _directory;
  final DateTime Function() _now;

  /// How long one request may take.
  final Duration timeout;

  static const int _inMemory = 30;
  static const Duration _found = Duration(days: 14);
  static const Duration _none = Duration(days: 2);

  /// A search answer or a page larger than this is not read.
  static const int _largest = 2 * 1024 * 1024;

  /// Least recently used first.
  final LinkedHashMap<String, _Kept> _memory = LinkedHashMap();
  final Map<String, Future<ArtistArt?>> _asking = {};

  /// Answers held in memory.
  int get kept => _memory.length;

  static Future<Directory?> _cacheDirectory() async {
    try {
      final cache = await getApplicationCacheDirectory();
      return Directory('${cache.path}/artist_art');
    } catch (_) {
      return null;
    }
  }

  static String _key(String name, String? channelId) =>
      '${channelId ?? ''}|${foldName(name)}';

  bool _fresh(_Kept kept, {bool knowsSongs = false}) {
    if (kept.art == null && knowsSongs && !kept.knewSongs) return false;
    return _now().difference(kept.at) < (kept.art == null ? _none : _found);
  }

  /// What is in memory already, to draw with at once.
  ArtistArt? peek(String name, {String? channelId}) {
    final kept = _memory[_key(name, channelId)];
    return kept != null && _fresh(kept) ? kept.art : null;
  }

  /// The art of the artist called [name], who has the songs or releases
  /// [titles]. Null when there is none, or it could not be asked for.
  /// [channelId] tells apart two artists of one name.
  Future<ArtistArt?> find(
    String name, {
    String? channelId,
    Iterable<String> titles = const [],
  }) {
    if (foldName(name).isEmpty) return Future.value(null);
    final keys = {
      for (final title in titles)
        if (titleKey(title) case final key
            when key.isNotEmpty && !_everybodys.contains(key))
          key,
    };
    final key = _key(name, channelId);
    return _asking[key] ??= _find(key, name, keys).whenComplete(() {
      _asking.remove(key); // block body: must not return a Future
    });
  }

  Future<ArtistArt?> _find(String key, String name, Set<String> titles) async {
    final knowsSongs = titles.isNotEmpty;
    var kept = _memory[key] ?? await _read(key);
    if (kept != null && _fresh(kept, knowsSongs: knowsSongs)) {
      _remember(key, kept);
      return kept.art;
    }
    ArtistArt? art;
    try {
      art = await _ask(name, titles);
    } on _TooLarge {
      art = null;
    } catch (e) {
      // Not an answer: asked again next time.
      debugPrint('ArtistArtService: $e');
      return null;
    }
    kept = (at: _now(), art: art, knewSongs: knowsSongs);
    _remember(key, kept);
    await _write(key, kept);
    return art;
  }

  void _remember(String key, _Kept kept) {
    _memory.remove(key);
    _memory[key] = kept;
    while (_memory.length > _inMemory) {
      _memory.remove(_memory.keys.first);
    }
  }

  Future<ArtistArt?> _ask(String name, Set<String> titles) async {
    final found = await _json(Uri.https('itunes.apple.com', '/search', {
      'entity': 'musicArtist',
      'limit': '5',
      'term': name,
    }));
    final wanted = foldName(name);
    final named = [
      for (final r in found)
        if (foldName('${r['artistName']}') == wanted) r,
    ];
    Map? match;
    if (titles.isEmpty) {
      // Nothing to prove it with: the name as written, and nobody else's.
      if (named.length == 1 &&
          '${named.single['artistName']}'.trim().toLowerCase() ==
              name.trim().toLowerCase()) {
        match = named.single;
      }
    } else {
      // Of several who share the name, the one with the most of the songs: one
      // common title proves little.
      var most = 0;
      for (final r in named.take(3)) {
        final works = await _json(Uri.https('itunes.apple.com', '/lookup', {
          'id': '${r['artistId']}',
          'entity': 'song',
          'limit': '200',
        }));
        final shared = {
          for (final w in works)
            for (final t in [w['trackName'], w['collectionName']])
              if (t is String && titles.contains(titleKey(t))) titleKey(t),
        }.length;
        if (shared > most) {
          most = shared;
          match = r;
        }
      }
    }
    final link = Uri.tryParse('${match?['artistLinkUrl']}');
    if (link == null || link.scheme != 'https' || link.host != 'music.apple.com') {
      return null;
    }
    final page = await _get(Uri.https(link.host, link.path));
    return page == null ? null : compute(parseArtistPage, page);
  }

  /// The `results` of a search or a lookup.
  Future<List<Map>> _json(Uri url) async {
    final body = await _get(url);
    if (body == null) return const [];
    return compute(_results, body);
  }

  static List<Map> _results(Uint8List body) {
    try {
      final json = jsonDecode(utf8.decode(body));
      return (json['results'] as List).whereType<Map>().toList();
    } catch (_) {
      return const [];
    }
  }

  /// The body at [url]; null if there is nothing there. Throws when the
  /// network did not answer.
  Future<Uint8List?> _get(Uri url) {
    Future<Uint8List?> read() async {
      final request = http.Request('GET', url)
        ..headers['user-agent'] = _userAgent
        ..headers['accept-language'] = 'en-US,en';
      final response = await _client.send(request);
      if (response.statusCode == 404) return null;
      if (response.statusCode != 200) {
        throw HttpException('${response.statusCode}', uri: url);
      }
      if ((response.contentLength ?? 0) > _largest) throw _TooLarge();
      final bytes = <int>[];
      await for (final piece in response.stream) {
        bytes.addAll(piece);
        if (bytes.length > _largest) throw _TooLarge();
      }
      return Uint8List.fromList(bytes);
    }

    return read().timeout(timeout);
  }

  Future<File?> _file(String key) async {
    final directory = await _directory();
    if (directory == null) return null;
    return File('${directory.path}/${sha1.convert(utf8.encode(key))}.json');
  }

  Future<_Kept?> _read(String key) async {
    try {
      final file = await _file(key);
      if (file == null || !await file.exists()) return null;
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final art = json['art'] as Map<String, dynamic>?;
      return (
        at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
        art: art == null ? null : ArtistArt.fromJson(art),
        knewSongs: json['knewSongs'] as bool,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, _Kept kept) async {
    try {
      final file = await _file(key);
      if (file == null) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({
        'at': kept.at.millisecondsSinceEpoch,
        'knewSongs': kept.knewSongs,
        'art': kept.art?.toJson(),
      }));
    } catch (e) {
      debugPrint('ArtistArtService: not kept on the phone: $e');
    }
  }
}
