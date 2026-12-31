// The rows of both queue pages against the real provider: the row that is
// touched is the one that is played or removed, also when its song is there
// twice.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/player/m3_queue_view.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/queue_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'm3/host.dart';
import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

class _Radio extends QuietInnerTube {
  _Radio(this.songs);

  final List<Track> songs;

  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) async =>
      songs;
}

void main() {
  final a = song('A'), x = song('X'), y = song('Y');
  final s1 = song('S1'), s2 = song('S2'), s3 = song('S3');

  late FakeAudio audio;
  late MusicProvider music;

  Future<void> play(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    final resolver = FakeResolver();
    for (final t in [a, x, y, s1, s2, s3]) {
      resolver.finish(t.id);
    }
    await tester.runAsync(() async {
      music = MusicProvider(
        audioService: audio,
        streamResolution: resolver.service,
        innerTubeService: _Radio([s1, s2, s3]),
        lyricsService: FakeLyricsWorld().service,
      );
      await settle(300);
      await music.playTrack(a);
      music.addListToQueue([x, y, x]);
      await waitUntil(
          () => audio.window.length == 3 && music.autoplayQueue.length == 3,
          'the queue');
    });
  }

  /// What a touch started runs in the test's own time, the links in real time.
  Future<void> until(
      WidgetTester tester, bool Function() done, String what) async {
    for (var i = 0; !done(); i++) {
      if (i > 300) fail('Waited for: $what');
      await tester.runAsync(() => settle(10));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      try {
        music.dispose();
      } catch (_) {}
    });
    await tester.pump(const Duration(seconds: 10));
  }

  List<String> queued() => [for (final t in music.queue) t.id];
  List<String> station() => [for (final t in music.autoplayQueue) t.id];

  for (final glass in [true, false]) {
    group(glass ? 'Glass' : 'Material You', () {
      Future<void> show(WidgetTester tester) async {
        final page = ChangeNotifierProvider<MusicProvider>.value(
          value: music,
          child: glass
              ? const QueueScreen()
              : const Scaffold(body: M3QueueView()),
        );
        const size = Size(600, 1600);
        if (glass) {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(MaterialApp(
              theme: GlassTheme.build(AccentColors.peach), home: page));
        } else {
          await pumpHost(tester, page, size: size);
        }
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      }

      Future<void> swipe(WidgetTester tester, Finder row) async {
        await tester.drag(row, const Offset(-560, 0));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      testWidgets('a queued song that is tapped plays and leaves the queue',
          (tester) async {
        await play(tester);
        await show(tester);
        await tester.tap(find.text('Song Y'));
        await until(tester, () => audio.audible == y.id, 'Y');
        expect(queued(), [x.id, x.id]);
        await close(tester);
      });

      testWidgets('of a song queued twice, the row swiped away goes',
          (tester) async {
        await play(tester);
        await show(tester);
        expect(find.text('Song X'), findsNWidgets(2));
        await swipe(tester, find.text('Song X').last);
        expect(queued(), [x.id, y.id]);
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets('a station song swiped away is not what plays next',
          (tester) async {
        await play(tester);
        await tester.runAsync(() async {
          for (var i = 0; i < 3; i++) {
            music.removeFromQueue(0);
          }
          await waitUntil(
              () =>
                  station().isNotEmpty &&
                  audio.nextWindowTrackId == station().first,
              'a station song next');
        });
        final next = station().first;
        await show(tester);
        await swipe(tester, find.text(music.autoplayQueue.first.trackName));
        expect(station(), isNot(contains(next)));
        await until(tester, () => audio.nextWindowTrackId == station().first,
            'the one after it next');
        await close(tester);
      });
    });
  }
}
