import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';

import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/ambient_backdrop.dart';
import 'package:music_streaming_app/widgets/blurred_backdrop.dart';
import 'package:music_streaming_app/widgets/liquid_glass_nav_bar.dart';

/// When the track changes, every surface that follows the artwork re-tints in ONE
/// moment: the nav bar and the mini player's accent, the Now Playing colour mesh,
/// and the artwork washes (Now Playing, queue, the shell). They used to take 350,
/// 380, 800, 450 and 900 ms, so the screen settled five times.

class _Provider extends MusicProvider {
  _Provider(this._track, this._palette);

  Track _track;
  PaletteGenerator? _palette;

  void change(Track t, PaletteGenerator p) {
    _track = t;
    _palette = p;
    notifyListeners();
  }

  @override
  Track? get currentTrack => _track;

  @override
  PaletteGenerator? get paletteGenerator => _palette;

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
  List<LyricsEntry>? get currentLyrics => null;

  @override
  bool get isMiniPlayerVisible => true;
}

Track _track(String id, String art) => Track(
      id: id,
      trackName: 'Borderline',
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
      albumArtUrl: art,
    );

PaletteGenerator _palette(Color c) =>
    PaletteGenerator.fromColors([PaletteColor(c, 100)]);

final _colourTweens = find.byWidgetPredicate((w) => w is TweenAnimationBuilder<Color?>);

/// The running clocks of the colour tweens on screen: their durations, and
/// whether each is moving right now.
List<({Duration? duration, bool animating, Curve curve})> _tweens(WidgetTester t) {
  final out = <({Duration? duration, bool animating, Curve curve})>[];
  for (final e in _colourTweens.evaluate()) {
    final state = (e as StatefulElement).state as ImplicitlyAnimatedWidgetState;
    // ignore: invalid_use_of_protected_member
    final clock = state.controller;
    out.add((
      duration: clock.duration,
      animating: clock.isAnimating,
      curve: (e.widget as TweenAnimationBuilder<Color?>).curve,
    ));
  }
  return out;
}
void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  test('the colour moment is one duration and one curve', () {
    expect(Motion.colour, const Duration(milliseconds: 600));
    expect(Motion.standard, Curves.easeOutCubic);
    expect(const BlurredBackdrop(image: AssetImage('x'), sigma: 60, scale: 1.6).fade, Motion.colour,
        reason: 'the Now Playing and queue wash cross-fade');
  });

  testWidgets('a track change re-tints nav bar, mini player and Now Playing together',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final provider = _Provider(_track('track1234567', ''), _palette(const Color(0xFF1E88E5)));
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach),
        home: Stack(children: [
          NowPlayingScreen(track: provider.currentTrack!),
          Align(
            alignment: Alignment.bottomCenter,
            child: LiquidGlassNavBar(
              currentIndex: 0,
              onTap: (_) {},
              searchMode: false,
              items: const [
                BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
                BottomNavigationBarItem(icon: Icon(Icons.explore), label: 'Explore'),
              ],
            ),
          ),
        ]),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));

    final before = _tweens(tester);
    expect(before.length, greaterThanOrEqualTo(3),
        reason: 'the nav bar, the mini player and the Now Playing mesh each tween '
            'the accent');
    expect(before.where((t) => t.animating), isEmpty, reason: 'at rest');

    // The song changes; the palette moves with it. ONE frame.
    provider.change(_track('track7654321', ''), _palette(const Color(0xFFE53935)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final during = _tweens(tester);
    expect(during.where((t) => t.animating).length, greaterThanOrEqualTo(3),
        reason: 'every accent tween starts in the same frame as the change');
    for (final t in during.where((t) => t.animating)) {
      expect(t.duration, Motion.colour);
      expect(t.curve, Motion.standard);
    }

    // They all arrive together: still moving just before the moment is over...
    await tester.pump(const Duration(milliseconds: 540));
    expect(_tweens(tester).where((t) => t.animating), isNotEmpty);
    // ...and every one of them has settled just after it.
    await tester.pump(const Duration(milliseconds: 60));
    expect(_tweens(tester).where((t) => t.animating), isEmpty);

    await tester.pumpWidget(const SizedBox());
    provider.dispose();
  });

  testWidgets('the shell wash cross-fades over the colour moment', (tester) async {
    final provider = _Provider(
        _track('track1234567', 'https://example.com/a.jpg'), _palette(const Color(0xFF1E88E5)));
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: const MaterialApp(home: Scaffold(body: AmbientBackdrop())),
    ));
    await tester.pump();
    final fades = tester
        .widgetList<BlurredBackdrop>(find.byType(BlurredBackdrop))
        .map((b) => b.fade)
        .toList();
    expect(fades, isNotEmpty);
    expect(fades, everyElement(Motion.colour));

    await tester.pumpWidget(const SizedBox());
    provider.dispose();
  });
}
