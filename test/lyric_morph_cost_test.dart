import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/lyrics_screen.dart';

/// What the lyrics morph COSTS, not how it looks (that is lyric_morph_test.dart
/// and morph_hero_test.dart).
///
/// The morph's builder used to rebuild the whole page subtree on every tick of
/// the 420ms collapse and the 200ms panel fade, including a NEW LyricsScreen
/// instance each time, even while that panel was still offstage.

class _Provider extends MusicProvider {
  @override
  Track? get currentTrack => Track(
        id: 'track1234567',
        trackName: 'Borderline',
        artistName: 'Tame Impala',
        albumName: 'Currents',
        previewUrl: '',
      );

  @override
  bool get isPlaying => true;

  @override
  Duration get duration => const Duration(minutes: 4);

  @override
  Duration get position => const Duration(seconds: 10);

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  bool get isLoadingLyrics => false;

  @override
  List<LyricsEntry>? get currentLyrics => [
        for (var i = 0; i < 8; i++)
          LyricsEntry(
            timeMs: i * 4000,
            endMs: i * 4000 + 3000,
            text: 'lyric line ${i + 1}',
          ),
      ];

  @override
  bool get hasSyncedLyrics => true;

  @override
  bool get isMiniPlayerVisible => false;
}

Widget _screen(_Provider provider) =>
    ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: MaterialApp(
        home: NowPlayingScreen(track: provider.currentTrack!),
      ),
    );

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
      'the lyric panel is built a handful of times across a whole open and '
      'close, not once per frame', (tester) async {
    var lyricBuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      if (element.widget is LyricsScreen) lyricBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    final provider = _Provider();
    await tester.pumpWidget(_screen(provider));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(lyricBuilds, 0, reason: 'player, not lyrics');

    // Open: the 420ms collapse, then the 200ms panel fade.
    await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
    await tester.pump();
    var frames = 0;
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      frames++;
    }
    expect(find.byType(LyricsScreen), findsOneWidget);

    // Close: the panel goes at once, then the artwork grows back.
    await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      frames++;
    }

    // Built when first wanted, again when the mode discs arrive with the end of
    // the fade, and again when they leave on close. A fourth, at no fixed frame, is the panel's own:
    // something it loads for real (outside the test's clock) lands during the run or does not.
    expect(lyricBuilds, lessThanOrEqualTo(4),
        reason: 'LyricsScreen built $lyricBuilds times over $frames frames');
    expect(lyricBuilds, greaterThan(0));
  });
}
