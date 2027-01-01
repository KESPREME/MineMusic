// AM5-A bug 1: autoplay sometimes does not continue after a song played from Search.
//
// Root cause: one empty or failed radio response hung the station fill forever (the retry awaited the
// job it was running inside), and every later fill hung behind it. These tests drive the provider's
// fill with a scripted InnerTube and check the invariant: the song that was played has a next song.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _song(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist $id',
      albumName: 'Album $id',
      previewUrl: '',
      durationMs: 200000,
      source: 'youtube',
    );

// Eleven characters, like a YouTube video id.
String _id(int i) => 'vid_${i.toString().padLeft(7, '0')}';

/// What the radio endpoint does, call by call: a list is an answer, a [String] is a failure.
class _ScriptedInnerTube extends Fake implements InnerTubeService {
  _ScriptedInnerTube(this.radio);

  final List<Object> radio;
  final List<String> radioSeeds = <String>[];

  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) async {
    radioSeeds.add(videoId);
    final step = radio.isEmpty ? <Track>[] : (radioSeeds.length <= radio.length ? radio[radioSeeds.length - 1] : radio.last);
    if (step is String) throw Exception(step);
    return step as List<Track>;
  }

  @override
  Future<void> warmUp() async {}

  @override
  String? get detectedCountry => null;

  @override
  Future<String?> connectionCountry() async => null;

  @override
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async => <Track>[];
}

List<Track> _station(int from) => [for (var i = 0; i < 8; i++) _song(_id(from + i))];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MusicProvider provider;

  MusicProvider make(_ScriptedInnerTube tube) {
    SharedPreferences.setMockInitialValues({});
    provider = MusicProvider(innerTubeService: tube);
    provider.debugAutoplayBackoff = List.filled(3, const Duration(milliseconds: 20));
    return provider;
  }

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  group('a song played from Search is followed by another (autoplay on)', () {
    final played = _song(_id(0));

    void playedFromSearch() {
      // Search plays the song inside its result list, with no playlist id.
      provider.debugSetPlaybackContext([played, _song(_id(90)), _song(_id(91))], played);
    }

    test('the first radio answer is empty: the retry fills the station instead of hanging', () async {
      final tube = _ScriptedInnerTube([<Track>[], _station(10)]);
      make(tube);
      playedFromSearch();
      await provider.debugAutoFill(played).timeout(const Duration(seconds: 20));
      expect(provider.autoplayQueue, isNotEmpty, reason: 'the song has a next song');
      expect(tube.radioSeeds, [played.id, played.id], reason: 'asked again after the empty answer');
    });

    test('the first radio request fails (network): the retry fills the station', () async {
      final tube = _ScriptedInnerTube(['socket closed', _station(20)]);
      make(tube);
      playedFromSearch();
      await provider.debugAutoFill(played).timeout(const Duration(seconds: 20));
      expect(provider.autoplayQueue, isNotEmpty);
    });

    test('one failed fill does not take autoplay down for every later song', () async {
      final tube = _ScriptedInnerTube([<Track>[], <Track>[], <Track>[], <Track>[], _station(30)]);
      make(tube);
      playedFromSearch();
      // Every attempt of the first song comes back empty...
      await provider.debugAutoFill(played).timeout(const Duration(seconds: 40));
      expect(provider.autoplayQueue, isEmpty);
      // ...and the next song still gets its station.
      final next = _song(_id(1));
      provider.debugSetCurrentTrack(next);
      await provider.debugAutoFill(next).timeout(const Duration(seconds: 40));
      expect(provider.autoplayQueue, isNotEmpty);
    });

    test('a song with no playlist context at all (a home card, an artist\'s top song) gets one too', () async {
      final tube = _ScriptedInnerTube([<Track>[], _station(40)]);
      make(tube);
      provider.debugSetCurrentTrack(played);
      await provider.debugAutoFill(played).timeout(const Duration(seconds: 20));
      expect(provider.autoplayQueue, isNotEmpty);
    });
  });
}
