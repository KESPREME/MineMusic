// What the lyric panel listens to.
//
// The panel is kept mounted behind the player (ticker-muted, offstage) so
// opening it costs no first frame. A broad `Provider.of` made it rebuild, list
// and all, on every notification the provider makes while nobody could see it.
// It now selects the fields its build reads, so an unrelated notification (a
// position tick, a download's progress) leaves it alone, and each field it does
// show still reaches the screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/lyrics_screen.dart';
import 'package:music_streaming_app/utils/color_utils.dart';
import 'package:music_streaming_app/widgets/lyric_line/lyric_line.dart';
import 'package:music_streaming_app/widgets/lyric_line/lyrics_skeleton.dart';
import 'package:music_streaming_app/widgets/lyrics_standalone_chrome.dart';
import 'package:music_streaming_app/widgets/thin_slider.dart';

Track _track(String id, String name) => Track(
      id: id,
      trackName: name,
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
    );

/// A provider whose every field the panel reads can be changed, and which can
/// announce a change to none of them.
class _Provider extends MusicProvider {
  Track? track = _track('track1234567', 'My Old Ways');
  List<LyricsEntry>? lines;
  bool loading = false;
  bool playing = false;
  Set<String> likedIds = {};
  Duration total = const Duration(minutes: 5);
  double vol = 0.5;
  PaletteGenerator? palette;

  /// Changes something, then announces it the way the real provider does.
  void change(void Function() edit) {
    edit();
    notifyListeners();
  }

  /// A notification that changed nothing the panel shows: a position tick, a
  /// download's progress, a search result.
  void unrelated() => notifyListeners();

  @override
  Track? get currentTrack => track;
  @override
  List<LyricsEntry>? get currentLyrics => lines;
  @override
  bool get isLoadingLyrics => loading;
  @override
  bool get hasSyncedLyrics => true;
  @override
  bool get isPlaying => playing;
  @override
  bool isSongLiked(String trackId) => likedIds.contains(trackId);
  @override
  Duration get duration => total;
  @override
  Duration get position => Duration.zero;
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  double get volume => vol;
  @override
  PaletteGenerator? get paletteGenerator => palette;
  @override
  double get playbackSpeed => 1.0;
}

List<LyricsEntry> _lines(List<String> texts) => [
      for (var i = 0; i < texts.length; i++)
        LyricsEntry(
          timeMs: i * 1000,
          endMs: (i + 1) * 1000,
          text: texts[i],
          words: [
            WordTiming(timeMs: i * 1000, durationMs: 1000, text: texts[i]),
          ],
        ),
    ];

Widget _tree(_Provider p, {bool standalone = false}) =>
    ChangeNotifierProvider<MusicProvider>.value(
      value: p,
      child: MaterialApp(
        home: standalone
            ? const LyricsScreen()
            : const Scaffold(
                body: LyricsScreen(
                  isEmbedded: true,
                  showHeader: false,
                  showBottomScrubber: false,
                ),
              ),
      ),
    );

/// The widget the panel's own `build` returned last. A rebuild of the panel
/// hands back a new instance, so identity across a notification says whether
/// the panel rebuilt for it.
Widget _panelBuild(WidgetTester tester) => tester.widget(
      find.descendant(
        of: find.byType(LyricsScreen),
        matching: find.byType(Scaffold),
      ),
    );

List<String?> _rowTexts(WidgetTester tester) => tester
    .widgetList<LyricLine>(find.byType(LyricLine))
    .map((w) => w.entry.text)
    .toList();

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late _Provider provider;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    provider = _Provider()..lines = _lines(['one', 'two', 'three']);
  });
  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  group('an unrelated notification', () {
    testWidgets('does not rebuild the embedded panel', (tester) async {
      await tester.pumpWidget(_tree(provider));
      await tester.pump();

      final before = _panelBuild(tester);
      provider.unrelated();
      await tester.pump();
      provider.unrelated();
      await tester.pump();

      expect(identical(_panelBuild(tester), before), isTrue,
          reason: 'a hidden panel must not rebuild for what it does not show');
    });

    testWidgets('does not rebuild the stand-alone header or scrubber',
        (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();

      final panel = _panelBuild(tester);
      final header = tester.widget(find.byType(LyricsMiniHeader));
      final scrubber = tester.widget(find.byType(LyricsMiniScrubber));
      provider.unrelated();
      await tester.pump();

      expect(identical(_panelBuild(tester), panel), isTrue);
      expect(identical(tester.widget(find.byType(LyricsMiniHeader)), header),
          isTrue);
      expect(
          identical(tester.widget(find.byType(LyricsMiniScrubber)), scrubber),
          isTrue);
    });
  });

  group('every field the panel shows still reaches it', () {
    testWidgets('the lyric', (tester) async {
      await tester.pumpWidget(_tree(provider));
      await tester.pump();
      expect(_rowTexts(tester), ['one', 'two', 'three']);

      provider.change(() => provider.lines = _lines(['alpha', 'beta']));
      await tester.pump();
      await tester.pump();

      expect(_rowTexts(tester), ['alpha', 'beta']);
    });

    testWidgets('a lookup in flight, then one that came back empty',
        (tester) async {
      provider.lines = null;
      provider.loading = true;
      await tester.pumpWidget(_tree(provider));
      await tester.pump();
      expect(find.byType(LyricsSkeleton), findsOneWidget);
      expect(find.text('No lyrics for this track'), findsNothing);

      provider.change(() {
        provider.loading = false;
        provider.lines = const [];
      });
      await tester.pump();

      expect(find.byType(LyricsSkeleton), findsNothing);
      expect(find.text('No lyrics for this track'), findsOneWidget);
    });

    testWidgets('a song of unknown length has no time left to tell',
        (tester) async {
      provider.total = Duration.zero;
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      expect(
          find.ancestor(
              of: find.text('-0:00'),
              matching:
                  find.byWidgetPredicate((w) => w is Visibility && !w.visible)),
          findsOneWidget);
    });

    testWidgets('a lyric never looked for is not said to be missing',
        (tester) async {
      provider.lines = null;
      provider.loading = false;
      await tester.pumpWidget(_tree(provider));
      await tester.pump();
      expect(find.text('No lyrics for this track'), findsNothing);
    });

    testWidgets('the track, in the header', (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      expect(find.text('My Old Ways'), findsOneWidget);

      provider.change(() => provider.track = _track('track7654321', 'Eventually'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Eventually'), findsOneWidget);
      expect(find.text('My Old Ways'), findsNothing);
    });

    testWidgets('whether the track is liked, in the header', (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);

      provider.change(() => provider.likedIds = {'track1234567'});
      await tester.pump();
      // The star grows into its new state.
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.byIcon(Icons.star_outline_rounded), findsNothing);
    });

    testWidgets('the palette, as the liked star\'s accent', (tester) async {
      provider.likedIds = {'track1234567'};
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      Color? star() => tester.widget<Icon>(find.byIcon(Icons.star_rounded)).color;
      expect(star(), const Color(0xFFE89838), reason: 'no palette: the fallback');

      final palette = PaletteGenerator.fromColors([
        PaletteColor(const Color(0xFF2266DD), 100),
      ]);
      provider.change(() => provider.palette = palette);
      await tester.pump();

      expect(star(), ColorUtils.getVibrantAccent(palette, const Color(0xFFE89838)));
      expect(star(), isNot(const Color(0xFFE89838)));
    });

    testWidgets('play state, in the scrubber', (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      provider.change(() => provider.playing = true);
      await tester.pump();

      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    });

    testWidgets('the duration, in the scrubber', (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      expect(find.text('-5:00'), findsOneWidget);

      provider.change(() => provider.total = const Duration(minutes: 3));
      await tester.pump();

      expect(find.text('-3:00'), findsOneWidget);
    });

    testWidgets('the volume, in the scrubber', (tester) async {
      await tester.pumpWidget(_tree(provider, standalone: true));
      await tester.pump();
      double volume() =>
          tester.widgetList<ThinSlider>(find.byType(ThinSlider)).last.value;
      expect(volume(), 0.5);

      provider.change(() => provider.vol = 0.8);
      await tester.pump();

      expect(volume(), 0.8);
    });
  });
}
