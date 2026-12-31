// What the listener does while something is still loading. Each test is one
// interleaving: the stream resolver answers only when the test says so.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:music_streaming_app/services/playback/playback_recovery.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// A radio the test answers by hand.
class _SlowRadio extends QuietInnerTube {
  final Completer<List<Track>> radio = Completer<List<Track>>();

  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) =>
      radio.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  late FakeLyricsWorld world;
  late MusicProvider provider;

  final a = song('A'), c = song('C'), b = song('B'), e = song('E');

  Future<void> start({QuietInnerTube? tube}) async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    world = FakeLyricsWorld();
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: tube ?? QuietInnerTube(),
      lyricsService: world.service,
    );
    await settle(400); // init subscribes to the player
  }

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  /// A is playing from [A, C] and C is already in the player's window.
  Future<void> playingA() async {
    resolver
      ..finish(a.id)
      ..finish(c.id);
    await provider.playTrackList([a, c], playlistId: 'first');
    await settle();
    expect(audio.audible, a.id);
    expect(audio.window, [a.id, c.id]);
  }

  /// B was tapped, from [B, E]; its stream is still being resolved.
  Future<void> tappedB() async {
    unawaited(provider.playTrackList([b, e], playlistId: 'second'));
    await settle();
    expect(provider.currentTrack?.id, b.id);
  }

  test('a previous song whose source cannot be built is left out quietly',
      () async {
    await start();
    audio.unbuildable.add(a.id);
    resolver
      ..finish(a.id)
      ..finish(c.id);

    // C is tapped, so A is the song put back in front of it.
    await provider.playTrackList([a, c], initialIndex: 1, playlistId: 'first');
    await settle();

    expect(audio.audible, c.id);
    expect(audio.window, [c.id]);
  });

  group('playback error recovery asks the provider', () {
    test('a fresh source is resolved again, not served from the cache',
        () async {
      await start();
      await playingA();
      resolver.ready.remove(a.id);

      var done = false;
      final source = audio.freshSource!(a.id, fileFailed: false)
        ..whenComplete(() => done = true);
      await settle();
      expect(done, isFalse, reason: 'the old URL was not reused');

      resolver.finish(a.id);
      expect((await source)?.tag, isNotNull);
    });

    test('a song the queue reached by itself and gave up is skipped, and the '
        'listener is told', () async {
      await start();
      resolver
        ..finish(a.id)
        ..finish(c.id)
        ..finish(e.id);
      await provider.playTrackList([a, c, e], playlistId: 'first');
      await settle(200);
      await audio.seekToNextInWindow(); // A ran out into C
      await settle();
      final messages = <String>[];
      provider.addListener(() {
        final m = provider.errorMessage;
        if (m != null) messages.add(m);
      });

      audio.onRecoveryStopped!(c.id, RecoveryStop.unplayable);
      await settle();

      expect(audio.audible, e.id);
      expect(provider.currentTrack?.id, e.id);
      expect(messages, contains("Couldn't play Song C. Skipping."));
    });

    test('a pause for repeated failures does not skip', () async {
      await start();
      await playingA();

      audio.onRecoveryStopped!(a.id, RecoveryStop.repeatedFailures);
      await settle();

      expect(provider.currentTrack?.id, a.id);
      expect(provider.errorMessage, contains('Playback paused'));
    });

    test('tapping another song leaves the failed one alone', () async {
      await start();
      await playingA();
      final before = audio.abandoned;

      await tappedB();

      expect(audio.abandoned, greaterThan(before));
    });
  });

  test('a song of unknown length reached by itself does not take the one before',
      () async {
    final u = song('U', durationMs: null);
    await start();
    resolver
      ..finish(a.id)
      ..finish(u.id);
    await provider.playTrackList([a, u], playlistId: 'first');
    await settle();
    audio.reportDuration(const Duration(seconds: 200));
    await settle();

    await audio.seekToNextInWindow(); // the player moves on by itself
    await settle();

    expect(provider.currentTrack?.id, u.id);
    expect(provider.duration, Duration.zero);
  });

  test('next while the tapped song loads plays the one after it', () async {
    await start();
    await playingA();
    await tappedB();

    resolver.finish(e.id);
    unawaited(provider.skipToNext());
    await settle();

    expect(audio.audible, e.id, reason: 'not the old list, and not silence');
    expect(provider.currentTrack?.id, e.id);
  });

  test('a tapped song that fails to load is not replaced by the next one',
      () async {
    await start();
    await playingA();
    resolver.finish(e.id);
    // Every leg answers "nothing" for B.
    provider.addListener(() {});
    unawaited(provider.playTrackList([b, e], playlistId: 'second'));
    await settle();
    resolver.fail(b.id);
    await settle(1500); // two retry backoffs

    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, b.id);
  });

  test('previous while the tapped song loads goes back, not into silence',
      () async {
    await start();
    await playingA();
    audio.reportPosition(const Duration(seconds: 30));
    await settle();
    await tappedB();

    unawaited(provider.skipToPrevious());
    await settle();
    resolver.finish(b.id);
    await settle();

    expect(audio.audible, a.id);
    expect(provider.currentTrack?.id, a.id);
  });

  test('play pressed while a song loads over a paused one', () async {
    await start();
    await playingA();
    await provider.pauseTrack();
    await settle();
    await tappedB();

    unawaited(provider.resumeTrack());
    await settle();
    expect(audio.audible, isNot(a.id),
        reason: 'the screen shows B: A must not start sounding under it');

    resolver.finish(b.id);
    await settle();
    expect(audio.audible, b.id);
  });

  test('stop while a song loads stays stopped', () async {
    await start();
    await playingA();
    await tappedB();

    await provider.stopTrack();
    resolver.finish(b.id);
    await settle();

    expect(audio.audible, isNull);
  });

  test('a file played from the Library is not replaced by a song that was loading',
      () async {
    await start();
    final dir = Directory.systemTemp.createTempSync('offline');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/song.m4a')
      ..writeAsBytesSync(List.filled(60 * 1024, 0));
    final local = Track(
      id: 'local_1',
      trackName: 'Mine',
      artistName: 'Me',
      albumName: '',
      previewUrl: file.path,
      source: 'local',
    );
    await playingA();
    await tappedB();

    await provider.playOfflineTrack(local, contextList: [local]);
    await settle();
    resolver.finish(b.id);
    await settle();

    expect(audio.audible, local.id);
    expect(provider.currentTrack?.id, local.id);
  });

  test('after a file from Local Files comes the next file, not the radio',
      () async {
    await start();
    final dir = Directory.systemTemp.createTempSync('offline');
    addTearDown(() => dir.deleteSync(recursive: true));
    Track local(int n) => Track(
          id: 'local_$n',
          trackName: 'Mine $n',
          artistName: 'Me',
          albumName: '',
          previewUrl: (File('${dir.path}/$n.m4a')
                ..writeAsBytesSync(List.filled(60 * 1024, 0)))
              .path,
          source: 'local',
        );
    final files = [local(1), local(2), local(3)];

    await provider.playOfflineTrack(files[0], contextList: files);
    await settle();
    expect(provider.upcomingCollection.map((t) => t.id), ['local_2', 'local_3']);
    expect(audio.windowTrackIds, containsAllInOrder(['local_1', 'local_2']),
        reason: 'the player holds the next file, to mix into');
    expect(provider.windowedTrack('local_1'), isNotNull,
        reason: 'the first song can be analysed too');

    await provider.skipToNext();
    await settle();
    expect(provider.currentTrack?.id, 'local_2');
  });

  test('the song just left is not taken out of what follows', () async {
    await start();
    // Longer than the player is given at once, with the song just left at the end.
    final list = [for (var i = 0; i < 8; i++) song('L$i'), c];
    for (final s in list) {
      resolver.finish(s.id);
    }
    await provider.playTrack(c, playlistTracks: [c], playlistId: 'p0');
    await settle();
    await provider.playTrack(list.first, playlistTracks: list, playlistId: 'p1');
    await settle();
    for (var i = 1; i < 8; i++) {
      await audio.seekToNextInWindow();
      await settle();
    }

    expect(audio.audible, list[7].id);
    expect(audio.nextWindowTrackId, c.id);
  });

  test('a playlist song that plays from a file stays in its playlist',
      () async {
    await start();
    final dir = Directory.systemTemp.createTempSync('offline');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = Track(
      id: 'local_1',
      trackName: 'Mine',
      artistName: 'Me',
      albumName: '',
      previewUrl: (File('${dir.path}/1.m4a')
            ..writeAsBytesSync(List.filled(60 * 1024, 0)))
          .path,
      source: 'local',
    );

    await provider.playTrack(file, playlistTracks: [file, a, b], playlistId: 'p1');
    await settle();

    expect(provider.currentPlaylistId, 'p1');
    expect(provider.upcomingCollection.map((t) => t.id), [a.id, b.id]);
  });

  test('a loading song does not show the previous song\'s time or length',
      () async {
    await start();
    await playingA();
    audio
      ..reportDuration(const Duration(seconds: 200))
      ..reportPosition(const Duration(seconds: 90));
    await settle();

    final unknown = song('U', durationMs: null);
    unawaited(provider.playTrack(unknown));
    await settle();

    expect(provider.position, Duration.zero);
    expect(provider.duration, Duration.zero);
    expect(
      world.log.where((call) => call.args['title'] == unknown.trackName),
      isEmpty,
      reason: 'lyrics are not asked for with the length of the song before',
    );
  });

  test('restarting a song while its lyrics load does not leave them loading',
      () async {
    await start();
    world[LyricsProvider.lrcRed]
        .reply(wordSyncedLines('words'), delay: const Duration(milliseconds: 200));
    resolver.finish(a.id);
    await provider.playTrack(a);
    audio.reportPosition(const Duration(seconds: 30));
    await settle();
    expect(provider.isLoadingLyrics, isTrue);

    await provider.skipToPrevious(); // more than 3 s in: restarts the song
    await settle(1000);

    expect(provider.currentTrack?.id, a.id);
    expect(provider.isLoadingLyrics, isFalse);
    expect(provider.currentLyrics, isNotEmpty);
  });

  test('next waiting for the radio does not replace a song tapped meanwhile',
      () async {
    final tube = _SlowRadio();
    await start(tube: tube);
    resolver
      ..finish(a.id)
      ..finish(b.id)
      ..finish(e.id);
    await provider.playTrack(a); // no list: next has to wait for the radio
    await settle();

    unawaited(provider.skipToNext());
    await settle();
    await provider.playTrack(b);
    await settle();
    tube.radio.complete([e]);
    await settle(200);

    expect(provider.currentTrack?.id, b.id);
    expect(audio.audible, b.id);
  });

  test('tapping a card that cannot play does not cancel the loading song',
      () async {
    await start();
    await playingA();
    await tappedB();

    await provider.playTrack(Track(
        id: 'MPREb_album', trackName: 'An album', artistName: '', albumName: '', previewUrl: ''));
    resolver.finish(b.id);
    await settle();

    expect(audio.audible, b.id);
  });

  test('losing the network does not start a paused song', () async {
    await start();
    final local = Track(
        id: 'local_2',
        trackName: 'Mine',
        artistName: 'Me',
        albumName: '',
        previewUrl: '/music/mine.m4a',
        source: 'local');
    // As a restored session leaves it: on screen, never started.
    provider.debugSetCurrentTrack(local);

    provider.goOffline();
    await settle();

    expect(audio.audible, isNull);
  });

  group('what comes next is changed while the player already holds songs', () {
    final d = song('D');
    final x = song('X');

    List<String> after() => audio.window.sublist(audio.index + 1);

    Future<void> album() async {
      await start();
      for (final t in [a, b, c, d, e, x]) {
        resolver.finish(t.id);
      }
      await provider.playTrackList([a, b, c, d], playlistId: 'album');
      await waitUntil(() => audio.window.length == 4, 'the window');
    }

    test('a song played next is next', () async {
      await album();
      provider.playNext(x);
      await waitUntil(() => after().length == 4, 'the new order');
      expect(after(), [x.id, b.id, c.id, d.id]);
      expect(audio.audible, a.id);
    });

    test('and the album goes on after it', () async {
      await album();
      provider.playNext(x);
      await waitUntil(() => after().firstOrNull == x.id, 'the new order');
      await audio.endSong();
      await waitUntil(() => provider.currentTrack?.id == x.id, 'X');
      expect(provider.queue, isEmpty);
      expect([for (final t in provider.upcomingCollection) t.id],
          [b.id, c.id, d.id]);
      expect(after(), [b.id, c.id, d.id]);
    });

    test('a song taken out of the album is not played, and undo puts it back',
        () async {
      await album();
      final mine = [a, b, c, d];
      final undo = provider.removeCollectionItem(0)!;
      await waitUntil(() => after().length == 2, 'the window without B');
      expect(after(), [c.id, d.id]);
      expect([for (final t in provider.upcomingCollection) t.id],
          [c.id, d.id]);
      expect(mine, hasLength(4), reason: 'the album itself is as it was');

      undo();
      await waitUntil(() => after().length == 3, 'the window with B');
      expect(after(), [b.id, c.id, d.id]);
    });

    test('undone after the next song started, it still comes', () async {
      await album();
      final undo = provider.removeCollectionItem(0)!;
      await waitUntil(() => after().length == 2, 'the window without B');
      await audio.endSong();
      await waitUntil(() => provider.currentTrack?.id == c.id, 'C');
      undo();
      expect([for (final t in provider.upcomingCollection) t.id],
          [b.id, d.id]);
    });

    test('shuffled, it is gone from the album order too', () async {
      await album();
      provider.toggleShuffle();
      final next = provider.upcomingCollection.first;
      final undo = provider.removeCollectionItem(0)!;
      provider.toggleShuffle();
      expect(provider.currentPlayingTracks, isNot(contains(next)));
      undo();
      expect([for (final t in provider.currentPlayingTracks!) t.id],
          [a.id, b.id, c.id, d.id]);
    });

    test('with something else playing, undo leaves it alone', () async {
      await album();
      final undo = provider.removeCollectionItem(0)!;
      await provider.playTrackList([e, x], playlistId: 'other');
      undo();
      expect([for (final t in provider.currentPlayingTracks!) t.id],
          [e.id, x.id]);
    });

    test('shuffling lays the window out again', () async {
      await album();
      provider.toggleShuffle();
      await settle(100);
      expect(after(), [for (final t in provider.upcomingCollection) t.id]);
    });

    Future<void> ended(Track into) async {
      await audio.endSong();
      await waitUntil(() => provider.currentTrack?.id == into.id, into.id);
      await settle(60);
    }

    List<String> coming() =>
        [for (final t in [...provider.queue, ...provider.upcomingCollection]) t.id];

    test('a queued song that is tapped is not up again', () async {
      await album();
      provider
        ..addToQueue(x)
        ..addToQueue(e);
      await provider.playQueued(provider.queue.last);
      await waitUntil(() => audio.audible == e.id, 'E');
      expect([for (final t in provider.queue) t.id], [x.id]);
      await settle(60);
      expect(after(), [x.id, b.id, c.id, d.id]);
    });

    test('a queued song that cannot be played now stays queued', () async {
      await album();
      provider.addToQueue(Track(
          id: 'MPREb_album',
          trackName: 'An album',
          artistName: '',
          albumName: '',
          previewUrl: ''));
      await expectLater(
          provider.playQueued(provider.queue.single), throwsStateError);
      expect(provider.queue, hasLength(1));
    });

    test('a song of the album played next leaves the album where it was',
        () async {
      await album();
      provider.playNext(c);
      await waitUntil(() => after().firstOrNull == c.id, 'C first');
      await ended(c);
      expect(coming(), [b.id, c.id, d.id]);
      for (final t in [b, c, d]) {
        await ended(t);
      }
      expect(coming(), isEmpty);
    });

    test('a skip right after the change goes to the new next song', () async {
      await start();
      for (final t in [a, b, c]) {
        resolver.finish(t.id);
      }
      await provider.playTrackList([a, b, c, d], playlistId: 'album');
      await waitUntil(() => after().length == 2, 'B and C; D is on its way');
      provider.playNext(x);
      resolver.finish(x.id);
      await provider.skipToNext();
      await waitUntil(() => audio.audible != a.id && audio.playing, 'a song');
      expect(audio.audible, x.id);
    });

    test('the same song twice in a row plays twice, then the next', () async {
      await album();
      provider.addListToQueue([x, x, e]);
      await waitUntil(() => after().firstOrNull == x.id, 'X');
      await ended(x);
      expect([for (final t in provider.queue) t.id], [x.id, e.id]);
      await audio.endSong(); // X again
      await waitUntil(() => provider.queue.length == 1, 'the second X');
      await settle(60);
      expect(provider.currentTrack?.id, x.id);
      expect(after().first, e.id);
      await ended(e);
      expect(coming(), [b.id, c.id, d.id]);
    });

    test('one of two is removed, the other stays', () async {
      await album();
      provider.addListToQueue([x, e, x]);
      provider.removeFromQueue(provider.queue.last);
      expect([for (final t in provider.queue) t.id], [x.id, e.id]);
      // A song of the album that is queued too: the row that was meant.
      provider.addToQueue(c);
      provider.removeFromQueue(provider.upcomingCollection[1]);
      expect(coming(), [x.id, e.id, c.id, b.id, d.id]);
    });

    test('a removed song goes back to its own place among doubles', () async {
      await album();
      provider.addListToQueue([x, e, x, b]);
      provider.removeQueueItem(3)!();
      expect([for (final t in provider.queue) t.id], [x.id, e.id, x.id, b.id]);
    });

    test('a queued song that cannot be found does not hold up the queue',
        () async {
      await album();
      final gone = song('GONE');
      resolver.fail(gone.id);
      provider.addListToQueue([gone, x]);
      await waitUntil(() => after().firstOrNull == x.id, 'X');
      await ended(x);
      expect(provider.queue, isEmpty);
    });

    test('an album with a song twice goes on from the right one', () async {
      await start();
      for (final t in [a, b, c, d]) {
        resolver.finish(t.id);
      }
      await provider
          .playTrackList([a, b, c, b.copyWith(), d], playlistId: 'album');
      await waitUntil(() => audio.window.length == 3, 'the window');
      await ended(b);
      expect(coming(), [c.id, b.id, d.id]);
      await ended(c);
      await ended(b);
      expect(coming(), [d.id]);
      provider.removeCollectionItem(0)!();
      expect(coming(), [d.id]);
      await ended(d);
      expect(coming(), isEmpty);
    });

    test('repeat all goes round by itself', () async {
      await start();
      resolver
        ..finish(a.id)
        ..finish(b.id);
      await provider.setAutoplayEnabled(false);
      provider.setRepeatMode(RepeatMode.all);
      await provider.playTrackList([a, b], playlistId: 'album');
      await waitUntil(() => after().length == 1, 'B');
      await ended(b);
      await waitUntil(() => after().firstOrNull == a.id, 'A again');
      await ended(a);
      expect(coming(), [b.id]);
    });

    test('shuffle off counts from the album again', () async {
      await album();
      provider.toggleShuffle();
      expect(provider.upcomingCollection, hasLength(3),
          reason: 'none is left behind the song playing');
      await ended(provider.upcomingCollection.first);
      provider.toggleShuffle();
      final id = provider.currentTrack!.id;
      expect(provider.currentPlayingTracks![provider.currentIndex].id, id);
    });
  });

  group('the station', () {
    test('switched off while the radio is asked, it stays empty', () async {
      final tube = _SlowRadio();
      await start(tube: tube);
      resolver
        ..finish(a.id)
        ..finish(b.id);
      await provider.playTrack(a);
      await settle(60);
      await provider.setAutoplayEnabled(false);
      tube.radio.complete([b, c]);
      await settle(100);
      expect(provider.autoplayQueue, isEmpty);
      expect(audio.window, [a.id]);
    });

    test('a song taken off it is not what plays next, undone it is', () async {
      final tube = _SlowRadio();
      await start(tube: tube);
      for (final t in [a, b, c, e]) {
        resolver.finish(t.id);
      }
      tube.radio.complete([b, c, e]);
      await provider.playTrack(a);
      await waitUntil(() => audio.window.length == 2, 'a station song');
      final first = provider.autoplayQueue.first.id;
      final second = provider.autoplayQueue[1].id;
      expect(audio.window.last, first);

      final undo = provider.removeStationItem(0)!;
      await waitUntil(() => audio.window.last == second, 'the second');
      undo();
      await waitUntil(() => audio.window.last == first, 'the first again');
      expect(provider.autoplayQueue.first.id, first);
    });
  });
}
