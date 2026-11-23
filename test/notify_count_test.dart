// How many times the provider announces one track start.
//
// Every announcement rebuilds the broad listeners and notes the session, so the
// number is the cost of a track change in rebuilds. The first test scripts a
// realistic start (the player advances, the palette resolves, the lyric race
// reports providers starting, answering and giving up) and holds the count under
// a ceiling. The rest pin that the lyric sheet still sees the race's progress,
// which no longer travels through the provider's own notification.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:music_streaming_app/widgets/lyric_providers_sheet.dart';

import 'support/fake_lyrics_world.dart';

const _ms = Duration(milliseconds: 1);

Track track(String title) => Track(
      id: 'vid_$title',
      trackName: title,
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
      durationMs: 237000,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeLyricsWorld world;
  late MusicProvider provider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    world = FakeLyricsWorld();
    world.service.raceGrace = _ms * 30;
    provider = MusicProvider(lyricsService: world.service);
    provider.debugSetCurrentTrack(track('Old'));
  });

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  test('one track start announces no more than a handful of times', () async {
    final next = track('New');
    provider.addToQueue(next);
    // Several providers answer, one slowly, the rest give up: the race reports
    // a dozen starts and a dozen results.
    world[LyricsProvider.lrcRed].reply(wordSyncedLines('winner'), delay: _ms * 5);
    world[LyricsProvider.kugou].reply(lineSyncedLines('other'), delay: _ms * 20);
    world[LyricsProvider.unison].reply(wordSyncedLines('slow'), delay: _ms * 200);

    // Let init's own work (home feed, local scan) finish: it is not a track start.
    await Future<void>.delayed(_ms * 600);
    var notifies = 0;
    provider.addListener(() => notifies++);

    await provider.debugAdvanceTo(next.id);
    await Future<void>.delayed(_ms * 400);

    expect(provider.currentTrack?.id, next.id);
    expect(provider.currentLyrics, isNotEmpty, reason: 'the lyrics still land');
    expect(notifies, lessThanOrEqualTo(8), reason: 'was 30 before the race went quiet');
  });

  test('the race reports to the sheet\'s channel, not to every listener',
      () async {
    world[LyricsProvider.lrcRed].reply(wordSyncedLines('winner'), delay: _ms * 5);
    await Future<void>.delayed(_ms * 600);

    var notifies = 0;
    var ticks = 0;
    provider.addListener(() => notifies++);
    provider.lyricsProgress.addListener(() => ticks++);

    await provider.fetchLyrics();
    await Future<void>.delayed(_ms * 100);

    expect(ticks, greaterThanOrEqualTo(2 * 3),
        reason: 'every provider that started also answered or was cancelled');
    // The lookup itself: lyrics requested, the winner applied.
    expect(notifies, lessThanOrEqualTo(3));
  });

  testWidgets('the live sheet still shows a provider fetching, then found',
      (tester) async {
    world[LyricsProvider.lrcRed].reply(wordSyncedLines('winner'), delay: _ms * 100);
    // The rest miss, a little later than the sheet's first frame.
    for (final p in LyricsProvider.values) {
      if (p != LyricsProvider.lrcRed) world[p].reply(null, delay: _ms * 20);
    }
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: provider),
        ChangeNotifierProvider<AccentController>(create: (_) => AccentController()),
      ],
      child: const MaterialApp(
        home: Scaffold(body: LyricProvidersSheet(mode: LyricProvidersMode.live)),
      ),
    ));
    expect(find.text('Fetching\u2026'), findsNothing);

    var notifies = 0;
    provider.addListener(() => notifies++);
    unawaited(provider.fetchLyrics());
    await tester.pump(_ms * 5);

    expect(find.text('Fetching\u2026'), findsWidgets,
        reason: 'starts reach the sheet through the progress channel');

    // Mid-race: the others have already missed, and the provider has said nothing
    // since the lookup began.
    await tester.pump(_ms * 30);
    expect(find.text('Fetching\u2026'), findsOneWidget,
        reason: 'only the slow winner is still out; the misses reached the sheet '
            'through the progress channel');
    expect(notifies, 1);

    await tester.pump(_ms * 200);
    await tester.pump(_ms * 200);
    expect(find.text('Found'), findsOneWidget);
    expect(find.text('Fetching\u2026'), findsNothing);
    expect(notifies, lessThanOrEqualTo(3));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(_ms * 500);
  });
}