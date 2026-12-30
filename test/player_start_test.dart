// A tap is silent at once and soon heard: the player is kept for the new song,
// and the first search result's link is looked for before it is tapped.

import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/audio_service.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_just_audio.dart';
import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

IndexedAudioSource _source(String id) =>
    AudioSource.uri(Uri.parse('https://x/$id'),
        tag: MediaItem(id: id, title: id));

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 80));

class _SearchTube extends QuietInnerTube {
  List<Track> found = [];

  @override
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async => found;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the player', () {
    late FakeJustAudio platform;
    late AudioService audio;

    setUp(() {
      mockAudioChannels();
      platform = FakeJustAudio();
      JustAudioPlatform.instance = platform;
      audio = AudioService();
    });

    tearDown(() => audio.dispose());

    Future<void> play(String id) async {
      audio.playSources([_source(id)]).ignore();
      await _settle();
    }

    test('is silenced at once and kept for the next song', () async {
      await play('a');
      final deck = platform.deck;

      await audio.silence();
      expect(deck.playing, isFalse);
      await play('b');

      expect(platform.decks, hasLength(1), reason: 'no new player is built');
      expect(platform.loads.last.uris, ['https://x/b']);
      expect(deck.playing, isTrue);
    });

    test('is kept when a new window replaces the sounding one', () async {
      await play('a');
      await play('b');

      expect(platform.decks, hasLength(1));
      expect(platform.deck.playing, isTrue);
    });
  });

  group('the app', () {
    late FakeAudio audio;
    late FakeResolver resolver;
    late _SearchTube tube;
    late MusicProvider provider;

    final a = song('A'), b = song('B');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      mockPlaybackChannels();
      audio = FakeAudio();
      resolver = FakeResolver();
      tube = _SearchTube();
      provider = MusicProvider(
        audioService: audio,
        streamResolution: resolver.service,
        innerTubeService: tube,
        lyricsService: FakeLyricsWorld().service,
      );
      await settle(400);
    });

    tearDown(() => provider.dispose());

    test('a tap silences the song before, without giving up the player',
        () async {
      resolver.finish(a.id);
      await provider.playTrack(a);
      await settle();
      final released = audio.released;

      provider.playTrack(b).ignore(); // its link is still being looked for
      await settle();

      expect(audio.playing, isFalse);
      expect(audio.silenced, 1);
      expect(audio.released, released);
    });

    test('the first result of a settled search is looked for once', () async {
      tube.found = [a, b];
      resolver.finish(a.id);

      await provider.searchTracks('song');
      await settle(900);
      await provider.searchTracks('song', forceRefresh: true);
      await settle(900);

      expect(resolver.asked, [a.id]);
    });

    test('a query still being typed asks for nothing', () async {
      tube.found = [a];
      await provider.searchTracks('so');
      await settle(200);
      tube.found = [b];
      await provider.searchTracks('song');
      await settle(900);

      expect(resolver.asked, [b.id]);
    });

    test('nothing is fetched ahead in low-data mode', () async {
      provider.toggleLowDataMode();
      tube.found = [a];
      await provider.searchTracks('song');
      await settle(900);

      expect(resolver.asked, isEmpty);
    });
  });

  group('looking ahead', () {
    late List<String> asked;
    late Map<String, Completer<LegResult?>> first;
    late StreamResolutionService service;

    setUp(() {
      asked = [];
      first = {};
      service = StreamResolutionService(
        sources: [
          StreamSource('first', (r) {
            asked.add('first');
            return (first[r.videoId] = Completer<LegResult?>()).future;
          }),
          StreamSource('second', (r) async {
            asked.add('second');
            return const LegResult(url: 'http://second', source: 'second');
          }, after: const Duration(seconds: 5)),
        ],
        validate: (_, __) async => true,
      );
    });

    const request = ResolveRequest(videoId: 'v', title: 't', artist: 'a');

    test('asks one source and no more, however it answers', () async {
      final ahead = service.prefetch(request);
      first['v']!.complete(null);
      await ahead;
      await _settle();

      expect(asked, ['first']);
    });

    test('a tap meanwhile shares it, and goes on if it finds nothing', () async {
      service.prefetch(request).ignore();
      final tapped = service.resolve(request);
      await _settle();
      first['v']!.complete(null);

      expect((await tapped)?.url, 'http://second');
      expect(asked, ['first', 'second']);
    });

    test('a tap after it takes its answer', () async {
      final ahead = service.prefetch(request);
      first['v']!
          .complete(const LegResult(url: 'http://first', source: 'first'));
      await ahead;

      expect((await service.resolve(request))?.url, 'http://first');
      expect(asked, ['first']);
    });
  });
}
