// A restore under a running provider: it reads the new lists and settings, the
// song plays on, and nothing it had in memory is written back over them.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart';
import 'package:music_streaming_app/services/backup/restore_signal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_lyrics_world.dart';
import '../support/fake_playback.dart';
import 'backup_fixtures.dart' as fx;

/// What AppRestoreHooks asks of the provider.
class _Hooks implements RestoreHooks {
  _Hooks(this.music);

  final MusicProvider music;

  @override
  Future<void> hold() => music.holdStoredData();

  @override
  Future<void> reload() => music.reloadStoredData();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late fx.Phone phone;
  late FakeAudio audio;
  late MusicProvider music;
  late BackupData file;

  final playing = song('A');

  List<String> liked() => [for (final t in music.likedSongs) t.id];
  Future<List<String>> storedLikes() async => fx.ids(
      (await SharedPreferences.getInstance()).getString('likedSongs'));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mm_live');
    phone = fx.Phone(temp);
    mockPlaybackChannels();

    // The file, from the other phone.
    SharedPreferences.setMockInitialValues({
      'likedSongs': fx.songs(['file1', 'file2']),
      'userPlaylists': '[]',
      'recentlyPlayed': fx.songs(['file1']),
      'repeatMode': 2,
      'autoQueueEnabled': false,
      'listening_log_v1': fx.log([(1790000000, 90000, 'file1')]),
    });
    final exported = await phone.service.export();
    file = await phone.service.read(exported.built.bytes);

    SharedPreferences.setMockInitialValues({
      'likedSongs': fx.songs(['here1']),
      'repeatMode': 0,
      'autoQueueEnabled': true,
    });
    audio = FakeAudio()..cached.add(playing.id);
    music = MusicProvider(
      audioService: audio,
      streamResolution: FakeResolver().service,
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    await settle(400);
    await music.playTrack(playing);
    await settle(200);
    expect(audio.audible, playing.id);
  });

  tearDown(() async {
    music.dispose();
    await settle();
    await temp.delete(recursive: true);
  });

  void stillPlaying() {
    expect(audio.audible, playing.id);
    expect(music.currentTrack?.id, playing.id);
  }

  test('replace: the lists and settings are read again, the song plays on',
      () async {
    await phone.service
        .restore(file, RestoreMode.replace, hooks: _Hooks(music));
    await settle(200);

    expect(liked(), ['file1', 'file2']);
    expect([for (final t in music.recentlyPlayed) t.id], ['file1']);
    expect(music.repeatMode.index, 2);
    expect(music.autoplayEnabled, isFalse);
    stillPlaying();
  });

  test('a like afterwards is saved on top of what was restored', () async {
    await phone.service
        .restore(file, RestoreMode.replace, hooks: _Hooks(music));

    music.likeSong(song('B'));
    await settle(200);

    expect(await storedLikes(), [song('B').id, 'file1', 'file2']);
  });

  // Either save would otherwise land on top of the values a restore writes.
  test('held, a save already on its way is done first', () async {
    music.likeSong(song('B'));
    await music.holdStoredData();
    expect(await storedLikes(), [song('B').id, 'here1']);
    await settle(400);
    expect(await storedLikes(), [song('B').id, 'here1']);
  });

  test('a like just before a restore is added to, and comes back with Undo',
      () async {
    final hooks = _Hooks(music);
    music.likeSong(song('B'));
    await phone.service.restore(file, RestoreMode.replace, hooks: hooks);
    expect(liked(), isNot(contains(song('B').id)));
    await phone.service.undo(hooks: hooks);
    await settle(200);
    expect(liked(), [song('B').id, 'here1']);
  });

  test('with a restore left unfinished nothing is written over it', () async {
    restoreUnfinished = true;
    addTearDown(() => restoreUnfinished = false);
    await music.reloadStoredData();
    music.likeSong(song('B'));
    await settle(400);
    expect(await storedLikes(), ['here1']);
  });

  test('held, a like tapped meanwhile is not written', () async {
    await music.holdStoredData();
    music.likeSong(song('B'));
    await settle(400);

    expect(await storedLikes(), ['here1']);
  });

  test('add: both likes, and this phone keeps its settings', () async {
    await phone.service.restore(file, RestoreMode.add, hooks: _Hooks(music));
    await settle(200);

    expect(liked(), ['here1', 'file1', 'file2']);
    expect(music.repeatMode.index, 0);
    expect(music.autoplayEnabled, isTrue);
    stillPlaying();
  });

  test('undo puts the running app back too', () async {
    final hooks = _Hooks(music);
    await phone.service.restore(file, RestoreMode.replace, hooks: hooks);
    await phone.service.undo(hooks: hooks);
    await settle(200);

    expect(liked(), ['here1']);
    expect(music.repeatMode.index, 0);
    expect(music.autoplayEnabled, isTrue);
    stillPlaying();
  });
}
