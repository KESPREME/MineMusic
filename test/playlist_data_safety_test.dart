import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// What is on disk and what is on screen must not lose each other.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  MusicProvider? provider;

  Map<String, Object?> stored(String id, {List<Object?>? tracks}) => {
        'id': id,
        'name': 'Name $id',
        'imageUrl': '',
        'tracks': tracks ?? [song('$id-1').toJson()],
      };

  MusicProvider make([Map<String, Object> prefs = const {}]) {
    SharedPreferences.setMockInitialValues(prefs);
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    return provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      lyricsService: FakeLyricsWorld().service,
    );
  }

  tearDown(() {
    provider?.dispose();
    provider = null;
  });

  Future<List<Object?>> onDisk() async {
    final prefs = await SharedPreferences.getInstance();
    return jsonDecode(prefs.getString('userPlaylists')!) as List<Object?>;
  }

  Future<List<Object?>> idsOnDisk() async =>
      [for (final e in await onDisk()) e is Map ? e['id'] : e];

  List<String> names(MusicProvider p) => [for (final pl in p.userPlaylists) pl.id];

  group('loading', () {
    test('one bad entry costs that entry, and no save writes it away', () async {
      final bad = {'id': 'bad', 'name': 5, 'imageUrl': '', 'tracks': <Object?>[]};
      final p = make({
        'userPlaylists': jsonEncode([stored('a'), bad, 'junk', stored('b')]),
      });
      await settle(400);
      expect(names(p), ['a', 'b']);

      p.deletePlaylistWithUndo('a');
      await settle(400);
      expect(await onDisk(), containsAll([bad, 'junk']));
      expect(await idsOnDisk(), containsAll(['b', 'bad']));
      expect(await idsOnDisk(), isNot(contains('a')));
    });

    test('one bad song costs that song, not the playlist', () async {
      final text = jsonEncode([
        stored('a', tracks: [
          song('one').toJson(),
          {'id': 'broken', 'duration': 'soon'},
          song('two').toJson(),
        ]),
      ]);
      final p = make({'userPlaylists': text});
      await settle(400);
      expect(p.playlistById('a')!.tracks.map((t) => t.id), [song('one').id, song('two').id]);

      await p.renamePlaylist('a', 'Renamed');
      await settle(400);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('userPlaylists_unreadable'), text,
          reason: 'what could not be read is still somewhere');
    });

    test('a stored list that is not a list is set aside before anything is saved', () async {
      final p = make({'userPlaylists': '{"half": '});
      await settle(400);
      expect(p.userPlaylists, isEmpty);

      await p.createPlaylistWith(name: 'New');
      await settle(400);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('userPlaylists_unreadable'), '{"half": ');
    });

    test('a playlist made while the app is starting joins the stored ones', () async {
      final p = make({
        'userPlaylists': jsonEncode([stored('a')]),
      });
      final made = await p.createPlaylistWith(name: 'New');
      await settle(400);
      expect(names(p), ['a', made!.id]);
      expect(await idsOnDisk(), ['a', made.id]);
    });

    test('a reload that finishes after a delete does not bring it back', () async {
      final p = make({
        'userPlaylists': jsonEncode([stored('a'), stored('b')]),
      });
      await settle(400);
      final reload = p.loadUserPlaylists();
      p.deletePlaylistWithUndo('a');
      await reload;
      await settle(400);
      expect(names(p), ['b']);
      expect(await idsOnDisk(), ['b']);
    });
  });

  group('liked songs and recently played', () {
    String tracks(List<String> ids) => jsonEncode([for (final id in ids) song(id).toJson()]);
    List<String> ids(List<String> names) => [for (final n in names) song(n).id];

    Future<List<Object?>> storedIds(String key) async {
      final prefs = await SharedPreferences.getInstance();
      return [
        for (final e in jsonDecode(prefs.getString(key)!) as List<Object?>) e is Map ? e['id'] : e
      ];
    }

    final lists = {
      'likedSongs': (MusicProvider p) => [for (final t in p.likedSongs) t.id],
      'recentlyPlayed': (MusicProvider p) => [for (final t in p.recentlyPlayed) t.id],
    };
    void remove(MusicProvider p, String key, String id) =>
        key == 'likedSongs' ? p.unlikeSong(id) : p.removeFromRecentlyPlayed(id);
    // The public way to put a song into each list without playing it.
    void add(MusicProvider p, String key, Track t) => key == 'likedSongs'
        ? p.likeSong(t)
        : p.restoreRecentlyPlayed([RemovedPlaylistTrack(index: 0, track: t)]);

    for (final MapEntry(key: key, value: shown) in lists.entries) {
      test('$key: one bad entry costs that entry, and is not written away', () async {
        final bad = {'id': 'broken', 'duration': 'soon'};
        final text = jsonEncode([song('a').toJson(), bad, 'junk', song('b').toJson()]);
        final p = make({key: text});
        await settle(400);
        expect(shown(p), ids(['a', 'b']));

        remove(p, key, song('a').id);
        await settle(400);
        expect(await storedIds(key), [song('b').id, 'broken', 'junk']);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('${key}_unreadable'), text, reason: 'a copy of what was there');
      });

      test('$key: a value that cannot be read at all is not written over', () async {
        final p = make({key: 5});
        await settle(400);
        add(p, key, song('new'));
        await settle(400);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(key), 5);
      });

      test('$key: a removal made while the read is running holds', () async {
        final p = make({key: tracks(['a', 'b'])});
        remove(p, key, song('a').id);
        await settle(400);
        expect(shown(p), ids(['b']));
        expect(await storedIds(key), ids(['b']));
      });
    }

    test('a song liked while the app is starting joins the stored ones', () async {
      final p = make({'likedSongs': tracks(['a', 'b'])});
      p.likeSong(song('new'));
      await settle(400);
      expect([for (final t in p.likedSongs) t.id], ids(['new', 'a', 'b']));
      expect(await storedIds('likedSongs'), ids(['new', 'a', 'b']));
    });

    test('liked and unliked again while the app is starting: not liked', () async {
      final p = make({'likedSongs': tracks(['a'])});
      p.likeSong(song('new'));
      p.toggleLike(song('new'));
      await settle(400);
      expect([for (final t in p.likedSongs) t.id], ids(['a']));
    });

    test('unliked and liked again while the app is starting: liked, once', () async {
      final p = make({'likedSongs': tracks(['a', 'b'])});
      p.unlikeSong(song('b').id);
      p.likeSong(song('b'));
      await settle(400);
      expect([for (final t in p.likedSongs) t.id], ids(['b', 'a']));
      expect(await storedIds('likedSongs'), ids(['b', 'a']));
    });
  });

  group('changes show at once', () {
    Future<MusicProvider> ready() async {
      final p = make({
        'userPlaylists': jsonEncode([stored('a')]),
      });
      await settle(400);
      return p;
    }

    Future<void> notifiesAtOnce(Future<void> Function(MusicProvider p) change) async {
      final p = await ready();
      var told = 0;
      p.addListener(() => told++);
      final done = change(p);
      expect(told, greaterThan(0), reason: 'the screen waits on no disk write');
      await done;
      await settle(400);
    }

    test('rename', () => notifiesAtOnce((p) => p.renamePlaylist('a', 'Z')));
    test('add a song', () => notifiesAtOnce((p) => p.addTrackToPlaylist('a', song('n'))));
    test('remove a song', () => notifiesAtOnce((p) => p.removeTrackFromPlaylist('a', song('a-1').id)));
    test('import',
        () => notifiesAtOnce((p) => p.importPlaylist(Playlist(id: 'PL', name: 'I', imageUrl: '', tracks: []))));
  });

  test('removing the playing song from its playlist leaves it playing', () async {
    final p = make();
    await settle(400);
    final a = song('A'), c = song('C');
    final pl = await p.createPlaylistWith(name: 'Mix', tracks: [a, c]);
    resolver
      ..finish(a.id)
      ..finish(c.id);
    await p.playTrackList([a, c], playlistId: pl!.id);
    expect(p.queueSourceLabel, pl.name);
    await settle();
    expect(audio.audible, a.id);

    await p.removeTrackFromPlaylist(pl.id, a.id);
    await settle();
    expect(audio.audible, a.id);
    expect(p.currentTrack?.id, a.id);
    expect(p.playlistById(pl.id)!.tracks.map((t) => t.id), [c.id]);
  });
}
