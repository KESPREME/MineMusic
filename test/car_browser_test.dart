import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/playback/car_browser.dart';
import 'package:music_streaming_app/services/playback/car_session.dart';
import 'package:music_streaming_app/services/playback/mine_audio_handler.dart';

Track song(int n) => Track(
    id: 'track$n',
    trackName: 'Track $n',
    artistName: 'Artist',
    albumName: 'Album',
    previewUrl: '',
    durationMs: 60000);

void main() {
  late CarLibrary library;
  late CarBrowser browser;
  late List<Track> songs;
  late List<String> calls;
  late MineAudioHandler handler;
  late CarPlayer player;
  Track? current;
  CarSelection? selected;

  CarLibrary source({bool offline = false, bool signedIn = true}) => CarLibrary(
      downloads: [songs.first],
      offline: offline,
      signedIn: signedIn,
      history: songs.reversed.toList(),
      quick: [songs.last],
      likes: songs,
      playlists: [Playlist(id: 'p', name: 'Trip', imageUrl: '', tracks: songs)],
      mixes: signedIn ? [(id: 'RD123', title: 'Morning', cover: '')] : [],
      search: (text) async {
        calls.add('search $text');
        return [songs.last];
      },
      mix: (id) async {
        calls.add('mix $id');
        return songs;
      });

  setUp(() {
    current = null;
    selected = null;
    calls = [];
    songs = List.generate(80, song);
    library = source();
    browser = CarBrowser(({required home, required car}) async => library);
    handler = MineAudioHandler(waitForPlayer: true);
    player = CarPlayer(
        library: ({required home}) async => library,
        start: (value) async {
          selected = value;
          return true;
        },
        resume: () async {
          calls.add('resume');
          return true;
        },
        skip: (t) async {
          calls.add('skip ${t.id}');
          return true;
        },
        action: calls.add,
        refresh: () {},
        current: () => current);
  });

  test('cold root never waits for a frame, library waits for restoration',
      () async {
    final tabs = await handler.getChildren('root');
    expect(tabs.map((t) => t.id), ['home', 'history', 'library', 'downloads']);
    expect(
        tabs.every((t) =>
            t.playable == false && t.artUri?.scheme == 'android.resource'),
        isTrue);
    final pending = handler.getChildren('downloads');
    final voice = handler.playFromSearch('');
    await Future<void>.delayed(Duration.zero);
    expect(selected, isNull);
    handler.attachCar(player);
    expect((await pending).single.title, 'Track 0');
    await voice;
    expect(selected!.tracks.single, songs.last);
    current = songs.first;
    await handler.playFromSearch('');
    expect(calls, ['resume']);
  });

  test('Home uses the selected picks and only resolves a known mix', () async {
    expect((await browser.children('quick')).single.title, 'Track 79');
    expect(await browser.children('RD123'), isEmpty);
    final mix = (await browser.children('mixes')).single;
    expect((await browser.children(mix.id)).first.title, 'Track 0');
    expect(calls, ['mix RD123']);
    library = source(signedIn: false);
    expect((await browser.children('mixes')).single.title, contains('Sign in'));
    expect((await browser.children('likes')).first.playable, isTrue);
  });

  test('library groups, manual and Android pages and a stable tap', () async {
    expect((await browser.children('library')).map((i) => i.id),
        ['lists', 'likes', 'albums', 'artists']);
    for (final id in ['lists', 'albums', 'artists']) {
      final group = (await browser.children(id)).single;
      expect((await browser.children(group.id)).first.title, 'Track 0');
    }
    final page = await browser.children('likes');
    expect(page.last.playable, isFalse);
    final next = await browser.children(page.last.id);
    expect(next.first.title, 'Track 32');
    final android = await browser.children('likes', {
      'android.media.browse.extra.PAGE': 2,
      'android.media.browse.extra.PAGE_SIZE': 16
    });
    expect(android.length, 16);
    expect(android.first.id, next.first.id);
    songs.clear();
    final row = browser.select(next.first.id)!;
    expect(row.index, 32);
    expect(row.tracks.length, 80);
    browser.clear();
    expect(browser.select(next.first.id), isNull);
  });

  test('offline uses only playable downloads and no network', () async {
    library = source(offline: true);
    expect((await browser.children('likes')).single.title, 'Track 0');
    expect((await browser.children('mixes')).single.playable, isFalse);
    expect((await browser.search('track 0', null)).single.title, 'Track 0');
    expect((await browser.search('missing', null)).single.playable, isFalse);
    expect(calls, isEmpty);
  });

  test('untrusted ids and page ranges cannot select files or trigger a mix',
      () async {
    for (final id in [
      '../track0',
      'https://example.org',
      'song/xyz/-1',
      'a' * 10000
    ]) {
      expect(browser.select(id), isNull);
      expect(await browser.children(id), isEmpty);
    }
    for (final p in [-1, '1', 1 << 45]) {
      expect(
          await browser
              .children('likes', {'android.media.browse.extra.PAGE': p}),
          isEmpty);
    }
    expect(calls, isEmpty);
    handler.attachCar(player);
    await handler.playFromMediaId('/tmp/whatever');
    expect(handler.playbackState.value.processingState,
        AudioProcessingState.error);
    expect(selected, isNull);
  });

  test('voice extras are typed and bounded, browser results queue at selection',
      () async {
    expect(carQuery('raw', {'android.intent.extra.artist': 1}), isNull);
    expect(carQuery('x' * 257, null), isNull);
    handler.attachCar(player);
    await handler.playFromSearch('raw', {
      'android.intent.extra.artist': 'Artist',
      'android.intent.extra.album': 'Album',
      'android.intent.extra.title': 'Track 79'
    });
    expect(calls, ['search Track 79 Artist Album']);
    expect(selected!.tracks.single, songs.last);
    final result = await handler.search('Track');
    await handler.playFromMediaId(result.last.id);
    expect(selected!.index, 1);
    expect(selected!.tracks, [songs.first, songs.last]);
  });

  test('missing content has a message, rejected playback has a session error',
      () async {
    library = CarLibrary(
        downloads: [],
        offline: true,
        signedIn: false,
        search: (_) async => [],
        mix: (_) async => []);
    handler.attachCar(player);
    final message = (await handler.getChildren('downloads')).single;
    expect(message.playable, isFalse);
    expect(message.title, contains('Download'));
    await handler.playFromSearch('unavailable');
    expect(handler.playbackState.value.processingState,
        AudioProcessingState.error);
    expect(handler.playbackState.value.errorMessage, contains('Downloads'));
    expect(selected, isNull);
  });

  test('queued pages are bounded even for a very large library', () async {
    songs = List.generate(1200, song);
    library = source();
    final page = await browser.children('likes', {
      'android.media.browse.extra.PAGE': 9,
      'android.media.browse.extra.PAGE_SIZE': 100,
    });
    expect(page.length, 100);
    final last = browser.select(page.last.id)!;
    expect(last.index, 999);
    expect(last.tracks.length, 1000);
  });

  test('pause cancels a pending voice result', () async {
    final pending = Completer<List<Track>>();
    library = CarLibrary(
        downloads: [],
        offline: false,
        signedIn: false,
        search: (_) => pending.future,
        mix: (_) async => []);
    handler.attachCar(player);
    final voice = handler.playFromSearch('song');
    await Future<void>.delayed(Duration.zero);
    await handler.pause();
    pending.complete(songs);
    await voice;
    expect(selected, isNull);
  });

  test('queue, skip, shuffle, repeat and like share the same player', () async {
    handler.attachCar(player);
    await handler.getChildren('downloads');
    handler.syncCar(songs.take(4).toList(), 2,
        liked: true, shuffle: true, repeat: 'one');
    expect(handler.queue.value.length, 4);
    expect(handler.playbackState.value.queueIndex, 2);
    expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.one);
    await handler.skipToQueueItem(3);
    await handler.customAction('like');
    await handler.customAction('shuffle');
    await handler.customAction('repeat');
    await handler.customAction('other');
    await handler.skipToQueueItem(-1);
    expect(calls, ['skip track3', 'like', 'shuffle', 'repeat']);
    expect(handler.playbackState.value.processingState,
        AudioProcessingState.error);
  });

  test('the phone\'s media card and a headset do not start car mode', () async {
    handler.onPlay = () async => calls.add('phone play');
    final early = handler.play();
    await Future<void>.delayed(Duration.zero);
    expect(calls, isEmpty);
    current = songs.first;
    handler.attachCar(player);
    await early;
    expect(calls, ['phone play']);
    expect((await handler.getChildren('recent')).single.title, 'Track 79');
    expect(handler.carActive, isFalse);

    // Nothing loaded: the song the card showed, not Quick picks.
    current = null;
    final shown = (await handler.getChildren('recent')).single.title;
    await handler.play();
    expect(selected!.tracks.single.trackName, shown);
    expect(handler.carActive, isFalse);

    await handler.getChildren('likes');
    expect(handler.carActive, isTrue);
  });

  test('a failed request leaves the song that is playing alone', () async {
    handler.attachCar(player);
    handler.playbackState.add(handler.playbackState.value.copyWith(
        processingState: AudioProcessingState.ready, playing: true));
    await handler.playFromMediaId('nothing');
    final state = handler.playbackState.value;
    expect(state.processingState, AudioProcessingState.ready);
    expect(state.playing, isTrue);
    expect(state.errorMessage, isNotNull);
    await handler.getChildren('likes');
    handler.syncCar(songs.take(2).toList(), 0,
        liked: false, shuffle: false, repeat: 'none');
    expect(handler.playbackState.value.errorMessage, isNull);
  });
}
