// How long a feed is kept, whose it is, and what it does when it opens over a
// song that is already playing.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_controller.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_memory.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/no_chance.dart';

Track _t(String id) => Track(
      id: id.padRight(11, 'x'),
      trackName: 'Song $id',
      artistName: 'Artist $id',
      albumName: '',
      previewUrl: '',
      albumArt: 'https://img/$id.jpg',
    );

final _pool = [for (var i = 0; i < 60; i++) _t('s$i')];
final _mine = _t('mine');

/// The app round a feed: who is signed in, what is playing and what time it is.
class _App {
  String who = 'me';
  Track? playing;
  DateTime now = DateTime(2027, 1, 1, 12);
  final played = <String>[];
  final feedback = <String>[];
  var fetches = 0;
  var empty = false, fails = false;
  Completer<void>? hold;
  final place = ExplorePlace();
  final memory = ExploreMemory(enabled: false);

  void wait(int minutes) => now = now.add(Duration(minutes: minutes));

  ExploreController feed() => ExploreController(
        engine: ExploreEngine(random: NoChance()),
        memory: memory,
        place: place,
        identity: () => who,
        nowPlaying: () => playing,
        now: () => now,
        fetchSources: (anchor) async {
          fetches++;
          await hold?.future;
          if (fails) throw StateError('offline');
          return ExploreSources(
              account: [if (!empty) ..._pool, if (playing != null) playing!]);
        },
        play: (track, upcoming) async {
          played.add(track.id);
          playing = track;
        },
        profileProvider: () => TasteProfile.build(events: const []),
        recordSwipeOutcome: (artist, {required wasAccepted}) =>
            feedback.add(artist),
        isCurrentTrack: (id) => playing?.id == id,
        isPlayingTrack: (id) => playing?.id == id,
        onAutoplayChanged: (_) {},
      );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('over a song that is playing', () {
    test('it is the first card, and nothing is started or queued', () async {
      final app = _App()..playing = _mine;
      final feed = app.feed();
      await feed.start(seed: _mine);
      final items = feed.session!.items;
      expect(items.first.id, _mine.id);
      expect(items.first.reason, CandidateReason.playingNow);
      expect(items.first.reasonText, 'Playing now');
      expect(items.where((i) => i.id == _mine.id), hasLength(1));
      expect(items.length, greaterThan(10));
      expect(feed.session!.currentIndex, 0);
      expect(app.played, isEmpty);
      expect(feed.leadsPlayback, isFalse);
      // Not one of the feed's picks.
      expect(app.memory.recentAges('me'), isEmpty);
    });

    test('its card is there at once, and the picks follow', () async {
      final app = _App()
        ..playing = _mine
        ..hold = Completer();
      final feed = app.feed();
      final start = feed.start(seed: _mine);
      expect(feed.session!.items.single.id, _mine.id);
      expect(feed.isLoading, isFalse);
      expect(feed.leadsPlayback, isFalse);
      app.hold!.complete();
      await start;
      expect(feed.session!.items.length, greaterThan(10));
      expect(app.fetches, 1);
      expect(app.played, isEmpty);
      expect(feed.leadsPlayback, isFalse);
    });

    for (final fails in [false, true]) {
      test(
          'with ${fails ? 'an error' : 'no picks'} there is a retry, not one '
          'card without a way out', () async {
        final app = _App()
          ..playing = _mine
          ..empty = true
          ..fails = fails;
        final feed = app.feed();
        await feed.start(seed: _mine);
        expect(feed.session, isNull);
        expect(feed.error, isNotNull);
        expect(feed.isLoading, isFalse);
        app
          ..empty = false
          ..fails = false;
        await feed.refresh();
        expect(feed.session!.items.length, greaterThan(10));
        expect(feed.error, isNull);
        expect(app.played, isEmpty);
      });
    }

    test('a song started while the feed loads is not cut off', () async {
      final app = _App()..hold = Completer();
      final feed = app.feed();
      final start = feed.start();
      app.playing = _mine;
      app.hold!.complete();
      await start;
      expect(feed.session!.items.length, greaterThan(10));
      expect(app.played, isEmpty);
      expect(feed.leadsPlayback, isFalse, reason: 'nor is its queue taken');
    });

    test('a feed that failed is refilled like any once it comes back',
        () async {
      final app = _App()
        ..playing = _mine
        ..fails = true;
      final feed = app.feed();
      await feed.start(seed: _mine);
      expect(feed.exhausted, isTrue);
      app.fails = false;
      await feed.start(seed: _mine);
      expect(feed.exhausted, isFalse);
      final before = feed.session!.items.length;
      await feed.settle(before - 2);
      expect(feed.session!.items.length, greaterThan(before));
    });

    test('a page closed during a refill adds nothing to the feed reopened',
        () async {
      final app = _App()..playing = _mine;
      final closed = app.feed();
      await closed.start(seed: _mine);
      app.hold = Completer();
      // Near the end, more are asked for.
      final refill = closed.settle(closed.session!.items.length - 2);
      await pumpEventQueue();
      closed.close();
      final again = app.feed();
      final before = again.session!.items.length;
      app.hold!.complete();
      await refill;
      expect(app.fetches, 2);
      expect(again.session!.items.length, before);
    });

    test('a page closed before the picks came gets them the next time',
        () async {
      final app = _App()
        ..playing = _mine
        ..hold = Completer();
      final closed = app.feed();
      unawaited(closed.start(seed: _mine));
      closed.close();
      app.hold = null;
      final again = app.feed();
      await again.start(seed: _mine);
      expect(again.session!.items.length, greaterThan(10));
    });

    test('a swipe plays the picks, and says nothing of the song left',
        () async {
      final app = _App()..playing = _mine;
      final feed = app.feed();
      await feed.start(seed: _mine);
      await feed.settle(1);
      expect(app.played, [feed.session!.items[1].id]);
      expect(feed.leadsPlayback, isTrue);
      expect(app.feedback, isEmpty);
      // Swiped back to, it is played like any card.
      await feed.settle(0);
      expect(app.played.last, _mine.id);
    });

    test('a song asked for is known as starting until the player has it',
        () async {
      final app = _App()..playing = _mine;
      final feed = app.feed();
      await feed.start(seed: _mine);
      expect(feed.startingId, isNull, reason: 'it was playing already');
      final landed = feed.settle(1);
      expect(feed.startingId, feed.session!.items[1].track.id);
      await landed;
      expect(feed.startingId, isNull);
    });

    test('with nothing playing the feed opens on a pick of its own', () async {
      final app = _App();
      final feed = app.feed();
      await feed.start(seed: _mine);
      expect(feed.session!.items.first.reason, isNot(CandidateReason.playingNow));
      expect(app.played, [feed.session!.items.first.id]);
      expect(feed.leadsPlayback, isTrue);
    });
  });

  group('coming back', () {
    test('within ten minutes the place is kept, after that it is not',
        () async {
      final app = _App();
      final feed = app.feed();
      await feed.start();
      await feed.settle(2);
      final first = feed.session!.sessionId;
      app.wait(9);
      await feed.renew(returning: true);
      expect(feed.session!.sessionId, first);
      expect(feed.session!.currentIndex, 2);
      app.wait(2);
      // Staying on the screen is not coming back.
      await feed.renew();
      expect(feed.session!.sessionId, first);
      await feed.renew(returning: true);
      expect(feed.session!.sessionId, isNot(first));
      expect(feed.session!.currentIndex, 0);
    });

    test('when it is the app that comes back, new cards but no sound',
        () async {
      final app = _App();
      final feed = app.feed();
      await feed.start();
      final first = feed.session!.sessionId;
      app
        ..playing = null
        ..wait(11);
      final plays = app.played.length;
      await feed.renew(returning: true, quietly: true);
      expect(feed.session!.sessionId, isNot(first));
      expect(feed.session!.currentIndex, 0);
      expect(app.played, hasLength(plays));
      // The next swipe plays as ever.
      await feed.settle(1);
      expect(app.played, hasLength(plays + 1));
    });

    test('a page closed and opened again takes up its place', () async {
      final app = _App();
      final closed = app.feed();
      await closed.start();
      await closed.settle(3);
      closed.close();
      app.wait(9);
      final plays = app.played.length;
      final again = app.feed();
      await again.start();
      expect(again.session!.sessionId, closed.session!.sessionId);
      expect(again.session!.currentIndex, 3);
      expect(app.fetches, 1);
      expect(app.played, hasLength(plays));
    });

    test('a reopened "Playing now" card is still the listener\'s', () async {
      final app = _App()..playing = _mine;
      final closed = app.feed();
      await closed.start(seed: _mine);
      closed.close();
      final again = app.feed();
      expect(again.session!.items.first.id, _mine.id);
      expect(again.leadsPlayback, isFalse);
    });

    test('too late, or by another account, it starts anew', () async {
      for (final change in [(_App a) => a.wait(11), (_App a) => a.who = 'you']) {
        final app = _App();
        final closed = app.feed();
        await closed.start();
        closed.close();
        change(app);
        final again = app.feed();
        expect(again.session, isNull);
        await again.start();
        expect(app.fetches, 2);
      }
    });

    test('the player gone elsewhere keeps the feed from moving on', () async {
      final app = _App();
      final feed = app.feed();
      await feed.start();
      app.playing = _mine;
      await feed.renew(returning: true);
      expect(feed.leadsPlayback, isFalse);
      await feed.settle(1);
      expect(feed.leadsPlayback, isTrue);
    });
  });

  group('another account or channel', () {
    test('a new session at once, under its own name', () async {
      final app = _App();
      final feed = app.feed();
      await feed.start();
      final first = feed.session!.sessionId;
      final playing = app.playing!.id;
      app.who = 'you';
      expect(feed.outdated, isTrue);
      await feed.renew();
      expect(feed.outdated, isFalse);
      expect(feed.session!.sessionId, isNot(first));
      expect(feed.session!.identity, 'you');
      // The song on is not cut off by the change.
      expect(feed.session!.items.first.id, playing);
      expect(app.played, [playing]);
      expect(app.memory.recentAges('you'), isEmpty);
      await feed.settle(1);
      expect(app.memory.recentAges('you'), isNotEmpty);
    });

    test('changed while loading, what was asked for is not shown', () async {
      final app = _App()..hold = Completer();
      final feed = app.feed();
      final start = feed.start();
      app.who = 'you';
      final held = app.hold!;
      app.hold = null;
      held.complete();
      await start;
      expect(app.fetches, 2);
      expect(feed.session!.identity, 'you');
    });
  });

  test('closed while loading, it plays and keeps nothing', () async {
    final app = _App()..hold = Completer();
    final feed = app.feed();
    final start = feed.start();
    feed.close();
    app.hold!.complete();
    await start;
    expect(app.played, isEmpty);
    expect(app.place.session, isNull);
  });
}
