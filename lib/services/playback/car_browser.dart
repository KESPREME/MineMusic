// Android Auto gets opaque handles to snapshots. A tap plays the list the
// driver saw, even if Home has refreshed or the library has been reordered.
import '../app_platform.dart';
import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:crypto/crypto.dart';

import '../../models/playlist.dart';
import '../../models/track.dart';

typedef CarMix = ({String id, String title, String cover});
typedef CarSelection = ({List<Track> tracks, int index, String title});
typedef _Group = ({
  String name,
  List<Track> tracks,
  String cover,
  String coverId
});
typedef CarCover = Future<Uri?> Function(String id, String url);

class CarLibrary {
  const CarLibrary({
    required this.downloads,
    required this.offline,
    required this.signedIn,
    required this.search,
    required this.mix,
    this.history = const [],
    this.likes = const [],
    this.playlists = const [],
    this.quick = const [],
    this.mixes = const [],
    this.local = const [],
    this.current,
  });

  final bool offline, signedIn;
  final List<Track> downloads, history, likes, quick, local;
  final Track? current;
  final List<Playlist> playlists;
  final List<CarMix> mixes;
  final Future<List<Track>> Function(String query) search, mix;

  Iterable<Track> get saved sync* {
    yield* downloads;
    yield* local;
    yield* likes;
    for (final list in playlists) {
      yield* list.tracks;
    }
  }
}

String? carQuery(String raw, Map<String, dynamic>? extras) {
  if (raw.length > 256) return null;
  final parts = <String>{};
  for (final key in ['title', 'artist', 'album']) {
    final value = extras?['android.intent.extra.$key'];
    if (value == null) continue;
    if (value is! String || value.length > 128) return null;
    if (value.trim().isNotEmpty) parts.add(value.trim());
  }
  final result = parts.isEmpty ? raw.trim() : parts.join(' ');
  return result.length <= 256 ? result : null;
}

const carRootExtras = {
  'android.media.browse.SEARCH_SUPPORTED': true,
  AndroidContentStyle.supportedKey: true,
  AndroidContentStyle.playableHintKey: AndroidContentStyle.listItemHintValue,
  AndroidContentStyle.browsableHintKey: AndroidContentStyle.gridItemHintValue,
};

String _token(String input) =>
    sha256.convert(utf8.encode(input)).toString().substring(0, 24);

String _label(String text) =>
    text.length <= 160 ? text : '${text.substring(0, 159)}…';

MediaItem carSong(Track t, String id, Uri? cover) => MediaItem(
      id: id,
      title: _label(t.trackName),
      artist: _label(t.artistName),
      album: _label(t.albumName),
      duration: t.length,
      artUri: cover,
    );

class CarBrowser {
  CarBrowser(this.load, {this.cover});

  final Future<CarLibrary> Function({required bool home, required bool car})
      load;
  final CarCover? cover;

  static const pageSize = 32;
  static const _limit = 1000;
  static const _roots = {
    'home': 'Home',
    'history': 'Recently played',
    'library': 'Library',
    'downloads': 'Downloads',
  };
  static const _library = {
    'lists': 'Playlists',
    'likes': 'Liked songs',
    'albums': 'Albums',
    'artists': 'Artists',
  };
  static const _home = {'quick': 'Quick picks', 'mixes': 'Mixes'};
  static String get _package => AppPlatform.applicationId;

  final _lists = <String, ({String title, List<Track> songs})>{};
  final _folders = <String, List<_Group>>{};
  final _mixes = <String, CarMix>{};

  void clear() {
    _lists.clear();
    _folders.clear();
    _mixes.clear();
  }

  void _remember<T>(Map<String, T> cache, String key, T value) {
    cache.remove(key);
    cache[key] = value;
    if (cache.length > (identical(cache, _folders) ? 4 : 128)) {
      cache.remove(cache.keys.first);
    }
  }

  MediaItem _folder(String id, String title, {Uri? art}) => MediaItem(
        id: id,
        title: _label(title),
        playable: false,
        artUri: art,
        extras: carRootExtras,
      );

  List<MediaItem> _menu(Map<String, String> items) => [
        for (final e in items.entries)
          _folder(e.key, e.value,
              art: Uri.parse(
                  'android.resource://$_package/drawable/car_${e.key}')),
      ];

  List<MediaItem> _message(String text) => [_folder('message', text)];

  Future<List<MediaItem>> children(String parent,
      [Map<String, dynamic>? options]) async {
    if (parent.length > 64) return [];
    if (parent == 'root') return _menu(_roots);
    if (parent == 'home') return _menu(_home);
    if (parent == 'library') return _menu(_library);
    if (parent == 'message') {
      return _message('Go back and choose another list.');
    }
    final page = options?['android.media.browse.extra.PAGE'] ?? 0;
    final size = options?['android.media.browse.extra.PAGE_SIZE'] ?? pageSize;
    if (page is! int ||
        size is! int ||
        page < 0 ||
        page >= _limit ||
        size < 1 ||
        size > 100 ||
        page * size >= _limit) {
      return [];
    }
    final paged = options?['android.media.browse.extra.PAGE'] != null;
    try {
      return await _children(parent, page * size, size, paged)
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      return _message('Couldn’t load this list. Try again.');
    }
  }

  Future<List<MediaItem>> _children(
      String parent, int start, int size, bool paged) async {
    final more =
        RegExp(r'^more/([0-9a-f]{24})/([0-9]{1,3})$').firstMatch(parent);
    if (more != null) {
      start = int.parse(more[2]!);
      parent = more[1]!;
    }
    final list = _lists[parent];
    if (list != null && list.songs.isEmpty) {
      return _message('No songs here yet.');
    }
    if (list != null) return _songs(parent, list.songs, start, size, paged);
    final folders = _folders[parent];
    if (folders != null) return _groups(parent, folders, start, size, paged);
    final mix = _mixes[parent];
    if (mix == null &&
        parent != 'recent' &&
        parent != 'history' &&
        parent != 'downloads' &&
        !_home.containsKey(parent) &&
        !_library.containsKey(parent)) {
      return [];
    }
    final lib =
        await load(home: _home.containsKey(parent), car: parent != 'recent');
    if (parent == 'recent') {
      final last = lib.current ?? lib.history.firstOrNull;
      return last == null
          ? <MediaItem>[]
          : await _tracks('Recently played', [last], 0, 1, true);
    }
    final downloaded = lib.downloads.map((t) => t.id).toSet();
    Iterable<Track> available(Iterable<Track> tracks) => tracks.where((t) =>
        !lib.offline || t.source == 'local' || downloaded.contains(t.id));
    final groups = <_Group>[];
    if (parent == 'mixes') {
      final rows = <MediaItem>[];
      if (lib.offline) return _message('Connect to the internet for mixes.');
      for (final m in lib.mixes.take(pageSize)) {
        final key = _token('mix/${m.id}');
        _remember(_mixes, key, m);
        rows.add(_folder(key, m.title, art: await cover?.call('', m.cover)));
      }
      if (rows.isEmpty && !lib.signedIn) {
        return _message('Sign in on your phone for personal mixes.');
      }
      return rows.isEmpty
          ? _message('No mixes yet.')
          : rows.skip(start).take(size).toList();
    } else if (parent == 'lists') {
      for (final p in lib.playlists.take(_limit)) {
        final songs = available(p.tracks).take(_limit).toList();
        if (lib.offline && songs.isEmpty) continue;
        groups
            .add((name: p.name, tracks: songs, cover: p.imageUrl, coverId: ''));
      }
    } else if (parent == 'albums' || parent == 'artists') {
      final byName = <String, List<Track>>{};
      final seen = <String>{};
      for (final t in available(lib.saved).take(10000)) {
        final title = (parent == 'albums' ? t.albumName : t.artistName).trim();
        if (title.isEmpty || !seen.add(t.id)) continue;
        (byName[title] ??= []).add(t);
      }
      for (final name in (byName.keys.toList()..sort()).take(_limit)) {
        final tracks = byName[name]!;
        groups.add((
          name: name,
          tracks: tracks.take(_limit).toList(),
          cover: tracks.first.albumArtUrl,
          coverId: tracks.first.id
        ));
      }
    } else {
      if (mix != null && lib.offline) {
        return _message('Connect to the internet for mixes.');
      }
      final songs = switch (parent) {
        'quick' => lib.quick,
        'likes' => lib.likes,
        'history' => lib.history,
        'downloads' => lib.downloads,
        _ => await lib.mix(mix!.id),
      };
      final title =
          _roots[parent] ?? _home[parent] ?? _library[parent] ?? mix!.title;
      return _tracks(title, available(songs), start, size, paged,
          empty: parent == 'downloads'
              ? 'Download songs on your phone to play them here.'
              : lib.offline
                  ? 'No offline songs here. Try Downloads.'
                  : 'No songs here yet.');
    }
    if (groups.isEmpty) return _message('Nothing here yet. Try another list.');
    final key = _token(jsonEncode([
      parent,
      for (final g in groups) [g.name, g.tracks.length]
    ]));
    _remember(_folders, key, groups);
    return _groups(key, groups, start, size, paged);
  }

  String _store(String title, List<Track> songs) {
    final key = _token(jsonEncode([title, for (final t in songs) t.id]));
    _remember(_lists, key, (title: title, songs: songs));
    return key;
  }

  Future<List<MediaItem>> _groups(String key, List<_Group> rows, int start,
          int size, bool paged) async =>
      [
        for (final group in rows.skip(start).take(size))
          _folder(_store(group.name, group.tracks), group.name,
              art: await cover?.call(group.coverId, group.cover)),
        if (!paged && start + size < rows.length)
          _folder('more/$key/${start + size}', 'More'),
      ];

  Future<List<MediaItem>> _tracks(
      String title, Iterable<Track> tracks, int start, int size, bool paged,
      {String empty = 'No songs here yet.'}) async {
    final songs = tracks.take(_limit).toList();
    if (songs.isEmpty) return _message(empty);
    return _songs(_store(title, songs), songs, start, size, paged);
  }

  Future<List<MediaItem>> _songs(String key, List<Track> songs, int start,
          int size, bool paged) async =>
      [
        for (var i = start; i < start + size && i < songs.length; i++)
          carSong(songs[i], 'song/$key/$i',
              await cover?.call(songs[i].id, songs[i].albumArtUrl)),
        if (!paged && start + size < songs.length)
          _folder('more/$key/${start + size}', 'More songs'),
      ];

  CarSelection? select(String id) {
    if (id.length > 40) return null;
    final match = RegExp(r'^song/([0-9a-f]{24})/([0-9]{1,3})$').firstMatch(id);
    if (match == null) return null;
    final list = _lists[match[1]];
    final index = int.parse(match[2]!);
    if (list == null || index >= list.songs.length) return null;
    return (tracks: list.songs, index: index, title: list.title);
  }

  Future<List<Track>> find(String query) async {
    final lib = await load(home: query.isEmpty, car: false);
    if (query.isEmpty) {
      if (!lib.offline && lib.quick.isNotEmpty) return lib.quick;
      return lib.downloads;
    }
    final words = query.toLowerCase().split(RegExp(r'\s+'));
    final found = <String, Track>{};
    for (final t in lib.downloads.followedBy(lib.local).take(10000)) {
      final text =
          '${t.trackName} ${t.artistName} ${t.albumName}'.toLowerCase();
      if (words.every(text.contains)) found[t.id] = t;
      if (found.length >= pageSize) break;
    }
    if (!lib.offline && found.length < pageSize) {
      try {
        final remote =
            await lib.search(query).timeout(const Duration(seconds: 4));
        for (final t in remote.take(pageSize)) {
          found.putIfAbsent(t.id, () => t);
        }
      } catch (_) {
        if (found.isEmpty) rethrow;
      }
    }
    return found.values.take(pageSize).toList();
  }

  Future<List<MediaItem>> search(
      String raw, Map<String, dynamic>? extras) async {
    final query = carQuery(raw, extras);
    if (query == null) return [];
    try {
      final tracks = await find(query).timeout(const Duration(seconds: 12));
      return await _tracks('Search results', tracks, 0, pageSize, true,
          empty: 'No matching songs.');
    } catch (_) {
      return _message('Search unavailable. Try Downloads.');
    }
  }
}
