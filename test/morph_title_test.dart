import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:music_streaming_app/widgets/player/morph_title.dart';
import 'package:music_streaming_app/widgets/player/scaled_box.dart';
import 'package:music_streaming_app/widgets/track_swap.dart';

/// The title, the artist and the two round buttons of the lyrics morph, fixed in
/// size and scaled, against the way they were drawn: a type size and a box size
/// lerped every frame.
///
/// As in morph_hero_test.dart the old widgets are copied in as the reference.

const _ts = [0.0, 0.25, 0.5, 0.75, 1.0];
const _pageW = 360.0;

TextStyle _oldTitle(double t) => AppFont.style(
      color: Colors.white,
      fontSize: ui.lerpDouble(24.0, 15.0, t)!,
      fontWeight: FontWeight.w700,
      letterSpacing: ui.lerpDouble(-0.3, 0.0, t)!,
      height: 1.15,
    );

TextStyle _oldArtist(double t) => AppFont.style(
      color: Colors.white.withValues(alpha: ui.lerpDouble(0.68, 0.65, t)!),
      fontSize: ui.lerpDouble(17.0, 13.0, t)!,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.1,
      height: 1.15,
    );

/// What the player built before, inside the same Positioned.
Widget _legacyBlock(double t, String title, String artist) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TrackTextSwap(
          identity: 'a',
          child: Text(title,
              style: _oldTitle(t), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        SizedBox(height: ui.lerpDouble(3.0, 2.0, t)!),
        TrackTextSwap(
          identity: 'a',
          lag: 0.18,
          child: Text(artist,
              style: _oldArtist(t),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ),
      ],
    );

Widget _fixedBlock(double t, String title, String artist) => MorphTitleBlock(
      t: t,
      identity: 'a',
      title: title,
      artist: artist,
    );

Widget _page(GlobalKey key, double t, Widget block) => Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: ColoredBox(
          color: const Color(0xFF202020),
          child: Stack(children: [
            Positioned(
              left: ui.lerpDouble(24.0, 78.0, t)!,
              top: ui.lerpDouble(420.0, 82.0, t)!,
              width: ui.lerpDouble(_pageW - 152, _pageW - 188, t)!,
              child: block,
            ),
          ]),
        ),
      ),
    );

Future<Uint8List> _pixels(GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  return (await image.toByteData())!.buffer.asUint8List();
}

({double mean, int max}) _diff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  var worst = 0;
  for (var i = 0; i < a.length; i++) {
    final int d = (a[i] - b[i]).abs();
    sum += d;
    worst = math.max(worst, d);
  }
  return (mean: sum / a.length, max: worst);
}

int _inked(Uint8List px) {
  var n = 0;
  for (var i = 0; i + 3 < px.length; i += 4) {
    if (px[i] > 0x60) n++;
  }
  return n;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('ScaledBox', () {
    testWidgets('takes the room of what it paints and lays its child out at '
        'maxWidth / scale', (tester) async {
      late BoxConstraints seen;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200),
            child: ScaledBox(
              scale: 0.5,
              child: LayoutBuilder(builder: (_, c) {
                seen = c;
                return const SizedBox(width: 100, height: 40);
              }),
            ),
          ),
        ),
      ));
      expect(tester.getSize(find.byType(ScaledBox)), const Size(50, 20));
      expect(seen.maxWidth, 400, reason: '200 offered, at half size is 400');
    });

    testWidgets('a tap lands on the painted box, not the laid-out one',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: ScaledBox(
            scale: 0.5,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox(width: 100, height: 40),
            ),
          ),
        ),
      ));
      await tester.tapAt(const Offset(40, 10)); // painted 0..50 x 0..20
      expect(taps, 1);
      await tester.tapAt(const Offset(70, 10)); // laid out, not painted
      expect(taps, 1);
    });
  });

  group('MorphTitleBlock', () {
    for (final texts in const [
      ('Borderline', 'Tame Impala'),
      // Truncated at rest, so the ellipsis has to move the way it used to.
      ('A Title Long Enough To Be Cut Short By Its Box', 'An Artist Name Long Enough To Be Cut'),
    ]) {
      testWidgets('pixels match the type that is resized every frame '
          '(${texts.$1.length} chars)', (tester) async {
        tester.view.physicalSize = const Size(_pageW, 520);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final report = StringBuffer('title "${texts.$1}":');
        for (final t in _ts) {
          final legacyKey = GlobalKey();
          await tester.pumpWidget(
              _page(legacyKey, t, _legacyBlock(t, texts.$1, texts.$2)));
          await tester.pump(const Duration(seconds: 1)); // the swap settles
          final legacy = (await tester.runAsync(() => _pixels(legacyKey)))!;

          final fixedKey = GlobalKey();
          await tester.pumpWidget(
              _page(fixedKey, t, _fixedBlock(t, texts.$1, texts.$2)));
          await tester.pump(const Duration(seconds: 1));
          final fixed = (await tester.runAsync(() => _pixels(fixedKey)))!;

          expect(_inked(legacy), greaterThan(100),
              reason: 'the reference frame has text in it (t=$t)');
          final d = _diff(legacy, fixed);
          report.write('\n  t=$t mean=${d.mean.toStringAsFixed(4)}/255 '
              'max=${d.max}/255');
          if (t == 0.0 || t == 1.0) {
            expect(d.max, lessThanOrEqualTo(1),
                reason: 'a resting frame must be the same pixels (t=$t)');
          } else {
            expect(d.mean, lessThanOrEqualTo(2.0),
                reason: 'mid-flight mean per-channel difference (t=$t)');
          }
        }
        // ignore: avoid_print
        print(report);
      });
    }

    testWidgets('the type is set at one size for the whole flight, not a new '
        'size per frame', (tester) async {
      double sizeOf(String text) => tester
          .widget<Text>(find.text(text))
          .style!
          .fontSize!;

      final legacySizes = <double>{};
      final fixedSizes = <double>{};
      for (var i = 1; i < 20; i++) {
        final t = i / 20;
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: _legacyBlock(t, 'Borderline', 'Tame Impala'),
        ));
        legacySizes.add(sizeOf('Borderline'));
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: _fixedBlock(t, 'Borderline', 'Tame Impala'),
        ));
        fixedSizes.add(sizeOf('Borderline'));
        fixedSizes.add(sizeOf('Tame Impala'));
      }
      expect(legacySizes.length, 19, reason: 'the old code: one size per frame');
      expect(fixedSizes, {24.0, 17.0},
          reason: 'one size each for the title and the artist');
    });

    testWidgets('the resting ends are real type, unscaled', (tester) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: _fixedBlock(0, 'Borderline', 'Tame Impala'),
      ));
      expect(tester.widget<Text>(find.text('Borderline')).style!.fontSize, 24);
      expect(tester.widget<ScaledBox>(find.byType(ScaledBox).first).scale, 1.0);

      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: _fixedBlock(1, 'Borderline', 'Tame Impala'),
      ));
      expect(tester.widget<Text>(find.text('Borderline')).style!.fontSize, 15);
      expect(tester.widget<Text>(find.text('Tame Impala')).style!.fontSize, 13);
      expect(tester.widget<ScaledBox>(find.byType(ScaledBox).first).scale, 1.0);
    });
  });

  group('the round buttons', () {
    // The button is a 42dp circle that is 36dp when landed (icon 22 -> 19). The
    // screen builds it at 42 and scales it about its top right corner, which is
    // the corner it is anchored by.
    Widget oldButton(double t) {
      final size = ui.lerpDouble(42.0, 36.0, t)!;
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.12),
          border: Border.all(
              color: Colors.white.withValues(alpha: 0.18), width: 0.6),
        ),
        child: Icon(Icons.more_horiz_rounded,
            color: Colors.white, size: ui.lerpDouble(22.0, 19.0, t)!),
      );
    }

    Widget newButton(double t) {
      final size = MorphButton.size(t);
      return Transform.scale(
        scale: MorphButton.scale(t),
        alignment: Alignment.topRight,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.12),
            border: Border.all(
                color: Colors.white.withValues(alpha: 0.18), width: 0.6),
          ),
          child: Icon(Icons.more_horiz_rounded,
              color: Colors.white, size: MorphButton.iconSize(t)),
        ),
      );
    }
    Widget page(GlobalKey key, double t, Widget button) => Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: const Color(0xFF202020),
              child: Stack(children: [
                Positioned(
                  right: ui.lerpDouble(24.0, 14.0, t)!,
                  top: ui.lerpDouble(420.0, 82.0, t)!,
                  child: button,
                ),
              ]),
            ),
          ),
        );

    testWidgets('pixels match the box that is resized every frame',
        (tester) async {
      tester.view.physicalSize = const Size(_pageW, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final report = StringBuffer('buttons:');
      for (final t in _ts) {
        final oldKey = GlobalKey();
        await tester.pumpWidget(page(oldKey, t, oldButton(t)));
        final legacy = (await tester.runAsync(() => _pixels(oldKey)))!;
        final newKey = GlobalKey();
        await tester.pumpWidget(page(newKey, t, newButton(t)));
        final fixed = (await tester.runAsync(() => _pixels(newKey)))!;

        expect(_inked(legacy), greaterThan(20),
            reason: 'the reference frame has a button in it (t=$t)');
        final d = _diff(legacy, fixed);
        report.write('\n  t=$t mean=${d.mean.toStringAsFixed(4)}/255 '
            'max=${d.max}/255');
        if (t == 0.0 || t == 1.0) {
          expect(d.max, lessThanOrEqualTo(1), reason: 'resting frame (t=$t)');
        } else {
          expect(d.mean, lessThanOrEqualTo(2.0), reason: 'mid-flight (t=$t)');
        }
      }
      // ignore: avoid_print
      print(report);
    });
  });

  group('on the real screen', () {
    testWidgets('the title and the buttons are where the lerped boxes put them '
        'at every frame of the flight', (tester) async {
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final provider = _Provider();
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: provider,
        child: MaterialApp(
          home: NowPlayingScreen(track: provider.currentTrack!),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final options = find.ancestor(
          of: find.byIcon(Icons.more_horiz_rounded),
          matching: find.byType(Container));
      final title = find.text('Borderline');
      void expectFrame(String when) {
        final b = tester.getRect(options.first);
        // The button's size says where in the flight this frame is.
        final t = ((42.0 - b.width) / 6.0).clamp(0.0, 1.0);
        expect(b.width, closeTo(42.0 - 6.0 * t, 0.01), reason: when);
        expect(b.height, closeTo(b.width, 0.01), reason: when);
        expect(b.right, closeTo(360.0 - (24.0 - 10.0 * t), 0.01),
            reason: '$when: anchored by its right edge');
        // The page's height moves a little while the lyrics open (the deck's), so
        // the start of the top edge is read off the screen, not assumed. What is
        // asserted is that the title and the button share one edge.

        final text = tester.getRect(title);
        expect(text.left, closeTo(24.0 + 54.0 * t, 0.01), reason: when);
        expect(text.top, closeTo(b.top, 0.01), reason: '$when: one top edge');
      }

      expectFrame('at rest');
      expect(tester.getRect(options.first).size, const Size(42, 42));
      expect(tester.getRect(options.first).top, 426, reason: 'heroH + 20');

      await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
      await tester.pump();
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        expectFrame('frame $i');
      }
      expect(tester.getRect(options.first).size, const Size(36, 36),
          reason: 'landed');
      expect(tester.getRect(title).left, closeTo(78, 0.01));
      expect(tester.getRect(options.first).top, closeTo(34, 0.01),
          reason: 'landed in the header');
    });

    testWidgets('the title keeps one type size from the first frame of the '
        'flight to the last', (tester) async {
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final provider = _Provider();
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: provider,
        child: MaterialApp(
          home: NowPlayingScreen(track: provider.currentTrack!),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      double size() =>
          tester.widget<Text>(find.text('Borderline')).style!.fontSize!;
      final atRest = size();
      final inFlight = <double>{};
      await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 30)); // 360 of 420ms
        inFlight.add(size());
      }
      await tester.pump(const Duration(milliseconds: 600));
      // Real type at rest, the large type for the whole flight, real type landed.
      expect(atRest, 24);
      expect(inFlight, {24.0});
      expect(size(), 15);
    });
  });
}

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
  List<LyricsEntry>? get currentLyrics => null;

  @override
  bool get isMiniPlayerVisible => false;
}