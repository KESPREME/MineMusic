// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/mini_player_visibility.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Someone',
      albumName: 'Record',
      previewUrl: '',
    );

class _Player extends MusicProvider {
  Track? track = _track('a');
  bool playing = true;
  bool loading = false;

  @override
  Track? get currentTrack => track;
  @override
  bool get isPlaying => playing;
  @override
  bool get isLoadingTrack => loading;
  // Nothing is loaded here, so a tap on the song there is comes to one of
  // these two.
  @override
  Future<void> pauseTrack() async {}
  @override
  Future<void> resumeTrack() async {}

  void change({bool? playing, bool? loading}) {
    this.playing = playing ?? this.playing;
    this.loading = loading ?? this.loading;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MiniPlayerVisibility.instance.debugReset();
  });

  test('Always by default, and the choice comes back after a restart',
      () async {
    final bar = MiniPlayerVisibility();
    await bar.load();
    expect(bar.mode, MiniPlayerMode.always);
    for (final mode in MiniPlayerMode.values) {
      await bar.setMode(mode);
      final again = MiniPlayerVisibility();
      await again.load();
      expect(again.mode, mode);
    }
  });

  test('a dismissal is for this session only', () async {
    final bar = MiniPlayerVisibility()..dismiss();
    expect(bar.dismissed, isTrue);
    final again = MiniPlayerVisibility();
    await again.load();
    expect(again.dismissed, isFalse);
  });

  test('shown, or the Now playing button in its place', () async {
    final player = _Player();
    final bar = MiniPlayerVisibility()..follow(player);
    expect(bar.shows(player), isTrue);
    expect(bar.offersNowPlaying(player), isFalse);

    bar.dismiss();
    expect(bar.shows(player), isFalse);
    expect(bar.offersNowPlaying(player), isTrue);
    bar.restore();
    expect(bar.shows(player), isTrue);

    await bar.setMode(MiniPlayerMode.hidden);
    expect(bar.shows(player), isFalse);
    expect(bar.offersNowPlaying(player), isTrue);

    // A sheet or page hiding it is another matter: no button for that.
    await bar.setMode(MiniPlayerMode.always);
    player.setHideMiniPlayer(true);
    expect(bar.shows(player), isFalse);
    expect(bar.offersNowPlaying(player), isFalse);
    player.setHideMiniPlayer(false);

    // Nothing loaded, nothing to offer.
    bar.dismiss();
    player.track = null;
    expect(bar.shows(player), isFalse);
    expect(bar.offersNowPlaying(player), isFalse);
  });

  test('Only while playing waits a little before it goes', () {
    fakeAsync((async) {
      final player = _Player();
      final bar = MiniPlayerVisibility()..follow(player);
      bar.setMode(MiniPlayerMode.whilePlaying);
      var told = 0;
      bar.addListener(() => told++);
      expect(bar.shows(player), isTrue);

      // Buffering between two songs does not flash it away.
      player.change(playing: false);
      async.elapse(MiniPlayerVisibility.grace ~/ 2);
      expect(bar.shows(player), isTrue);
      player.change(loading: true);
      async.elapse(MiniPlayerVisibility.grace * 2);
      expect(bar.shows(player), isTrue, reason: 'a song on its way counts');
      player.change(loading: false, playing: true);
      expect(told, 0);

      player.change(playing: false);
      async.elapse(MiniPlayerVisibility.grace);
      expect(bar.shows(player), isFalse);
      expect(bar.offersNowPlaying(player), isTrue);
      expect(told, 1);

      player.change(playing: true);
      expect(bar.shows(player), isTrue, reason: 'back at once');
      expect(told, 2);
    });
  });

  test('switched to Only while playing on a paused song, it goes at once',
      () async {
    final player = _Player()..playing = false;
    final bar = MiniPlayerVisibility()..follow(player);
    expect(bar.shows(player), isTrue);
    await bar.setMode(MiniPlayerMode.whilePlaying);
    expect(bar.shows(player), isFalse);
  });

  test('a song or a collection the listener starts brings a dismissed bar back',
      () async {
    final player = _Player();
    final bar = MiniPlayerVisibility.instance..follow(player);
    bar.dismiss();
    await player.playTrack(player.track!);
    expect(bar.dismissed, isFalse);

    bar.dismiss();
    await player.playTrackList([player.track!]);
    expect(bar.dismissed, isFalse);

    bar.dismiss();
    await player.playOfflineTrack(_track('a'));
    expect(bar.dismissed, isFalse);
  });

  test('the queue moving on by itself keeps it dismissed', () async {
    final player = _Player();
    final bar = MiniPlayerVisibility.instance..follow(player);
    bar.dismiss();
    // What the advance, a skip and a retry ask for.
    await player.playTrack(player.track!,
        setContext: false, clearQueue: false, byListener: false);
    await player.playTrack(player.track!,
        setContext: false, clearQueue: false);
    await player.playTrack(player.track!, byListener: false);
    expect(bar.dismissed, isTrue);
    player.track = _track('b');
    player.change();
    expect(bar.dismissed, isTrue);
  });
}
