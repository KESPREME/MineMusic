// Start-up: what is read side by side, and what still has to come first.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/session/session_snapshot.dart';
import 'package:music_streaming_app/services/session/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final songs = [for (final n in ['A', 'B', 'C']) song(n)];
  late MusicProvider provider;
  late FakeAudio audio;

  Map<String, Object> saved({Map<String, Object> more = const {}}) => {
        'userPlaylists': jsonEncode([
          Playlist(id: 'p', name: 'Mine', imageUrl: '', tracks: songs).toJson()
        ]),
        'likedSongs': jsonEncode([songs.first.toJson()]),
        'session_v1_core': SessionCore(
          track: songs[2],
          context: songs,
          order: [songs[2].id, songs[0].id, songs[1].id],
          playlistId: 'p',
          shuffle: true,
        ).encode(),
        ...more,
      };

  void start({SessionStore? store}) {
    mockPlaybackChannels();
    provider = MusicProvider(
      audioService: audio = FakeAudio(),
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
      sessionStore: store ?? (SessionStore()..enable()),
    );
  }

  tearDown(() => provider.dispose());

  test('a slow session read does not hold up the library', () async {
    SharedPreferences.setMockInitialValues(saved());
    final gate = Completer<void>();
    start(
      store: SessionStore(prefs: () async {
        await gate.future;
        return SharedPreferences.getInstance();
      })
        ..enable(),
    );
    await settle(600);

    expect(provider.userPlaylists.map((p) => p.name), ['Mine']);
    expect(provider.likedSongs.map((t) => t.id), [songs.first.id]);

    // Nothing the player says is acted on until every store is in.
    audio.reportDuration(const Duration(seconds: 10));
    await settle();
    expect(provider.duration, Duration.zero);

    gate.complete();
    await settle(600);
    expect(provider.currentTrack?.id, songs[2].id);
    audio.reportDuration(const Duration(seconds: 10));
    await settle();
    expect(provider.duration, const Duration(seconds: 10));
  });

  // The session is restored with the shuffle setting, so settings come first.
  test('the restored list keeps its shuffled order', () async {
    SharedPreferences.setMockInitialValues(
        saved(more: {'shuffleEnabled': true}));
    start();
    await settle(600);

    expect(provider.upcomingCollection.map((t) => t.id), [songs[0].id, songs[1].id]);
  });

  // So does offline mode, before anything goes to the network.
  test('an app left offline starts up offline', () async {
    SharedPreferences.setMockInitialValues(saved(
        more: {'offlineMode': true, 'userManuallySetOffline': true}));
    start();
    await settle(600);

    expect(provider.isOfflineMode, isTrue);
    // What the offline branch says, not the silence of a start that went online.
    expect(provider.errorMessage,
        anyOf('Currently in offline mode.', contains('Tap to go online')));
  });
}
