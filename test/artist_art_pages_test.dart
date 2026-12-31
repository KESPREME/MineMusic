// Both artist pages with Apple's photo and name logo, everything made up.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_artist_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/presentation/detail/artist_art_view.dart';
import 'package:music_streaming_app/presentation/detail/artist_page.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/services/artist_art/artist_art_service.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_art_fakes.dart';
import 'detail_fakes.dart';

/// A provider with the two other ways of saving data switchable.
class _Music extends DetailProvider {
  bool lowData = false;
  bool apple = true;

  @override
  bool get isLowDataMode => lowData;

  @override
  bool get artistPhotosFromApple => apple;
}

/// A picture that is decoded when the test says so.
class _Gated extends ImageProvider<_Gated> {
  _Gated(this.bytes, this.gate);

  final Uint8List bytes;
  final Future<bool> gate;

  @override
  Future<_Gated> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Gated key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(gate.then((ok) async {
        if (!ok) throw StateError('not to be had');
        final codec =
            await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
        return ImageInfo(image: (await codec.getNextFrame()).image);
      }));
}

Future<Uint8List> _png(int w, int h, Color color, {double filled = 1}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, w * filled, h.toDouble()), Paint()..color = color);
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

ArtistDetailData _data({String hero = '', List<DetailShelf>? shelves}) =>
    ArtistDetailData(
      name: 'Nova',
      heroImageUrl: hero,
      topSongs: [detailTrack('a', name: 'Night Drive')],
      shelves: shelves ?? const [],
    );

const _m3 = M3ArtistPage(artistId: 'UCx', artistName: 'Nova');
const _glass = ArtistDetailScreen(artistId: 'UCx', artistName: 'Nova');

const Color _portrait = Color(0xFF304050);

final _photo = find.byKey(const ValueKey('artist_art_photo'));
final _logo = find.byKey(const ValueKey('artist_logo'));
final _name = find.byKey(const ValueKey('artist_name'));

void main() {
  late _Music music;
  late AppleFake apple;
  late Uint8List portrait, white, black, deepRed;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null &&
          msg.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    music = _Music();
    await ready.future
        .timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
    portrait = await _png(90, 60, _portrait);
    white = await _png(80, 20, const Color(0xFFFFFFFF));
    black = await _png(80, 20, const Color(0xFF000000));
    // Lana Del Rey's red, over part of the box as lettering is.
    deepRed = await _png(80, 20, const Color(0xFFAD000A), filled: .3);
  });

  setUp(() {
    // Where the picture cache would put YouTube's pictures.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => Directory.systemTemp.path);
    music
      ..reset()
      ..lowData = false
      ..apple = true;
    apple = AppleFake(artists: [
      const AppleArtist(1, 'Nova', songs: ['Night Drive']),
    ]);
    ArtistArtService.instance = apple.service();
    ArtistArtImages.debugProvider = (url) =>
        MemoryImage(url.contains('logo') ? white : portrait);
    ArtworkPaletteResolver.debugClear();
    ArtworkPaletteResolver.debugProvider = (_) => MemoryImage(portrait);
  });

  tearDown(() {
    ArtistArtImages.debugProvider = null;
    ArtworkPaletteResolver.debugProvider = null;
    PaintingBinding.instance.imageCache.clear();
  });

  /// Lets background isolates, decoding and the frames after them run.
  Future<void> work(WidgetTester tester, [int rounds = 25]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    Brightness brightness = Brightness.dark,
    Size size = const Size(412, 915),
    double textScale = 1,
    bool rtl = false,
    bool reduced = false,
  }) async {
    // No picture of YouTube's can be had here; only that is let through.
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.library == 'image resource service') return;
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: music,
      child: MaterialApp(
        theme: page is M3ArtistPage
            ? M3Theme.build(
                scheme: schemeFromSeed(M3Color.fallbackSeed, brightness),
                black: false)
            : ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced,
              textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
        ),
        home: page,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// The colour on screen a little above the middle of [picture].
  Future<Color> painted(WidgetTester tester, Finder picture) async {
    RenderObject boundary = tester.renderObject(picture);
    while (boundary is! RenderRepaintBoundary) {
      boundary = boundary.parent!;
    }
    final layer = boundary;
    final box = tester.renderObject<RenderBox>(picture);
    final at = box.localToGlobal(
        Offset(box.size.width / 2, box.size.height * .4),
        ancestor: layer);
    return (await tester.runAsync(() async {
      final image = await layer.toImage();
      final data = (await image.toByteData())!;
      final i = (at.dy.round() * image.width + at.dx.round()) * 4;
      image.dispose();
      return Color.fromARGB(data.getUint8(i + 3), data.getUint8(i),
          data.getUint8(i + 1), data.getUint8(i + 2));
    }))!;
  }

  /// Takes the page down and lets its timers run out.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Future<void> answer(WidgetTester tester, [ArtistDetailData? data]) async {
    music.artists.last.complete(data ?? _data());
    await work(tester);
  }

  for (final (what, page, brightness) in [
    ('Material You, dark', _m3, Brightness.dark),
    ('Material You, light', _m3, Brightness.light),
    ('glass', _glass, Brightness.dark),
  ]) {
    testWidgets('$what: Apple\'s photo and logo, the name still read out',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, page, brightness: brightness);
      await answer(tester);
      expect(_photo, findsOneWidget);
      expect(_logo, findsOneWidget);
      expect(_name, findsNothing);
      expect(find.bySemanticsLabel('Nova'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Nova')),
          isSemantics(isHeader: true));
      expect(apple.lookups, ['1']);
      expect(tester.takeException(), isNull);
      // What is painted, not what is asked for: the fade once stood still
      // half way, with both photos to be seen.
      final seen = await painted(tester, _photo);
      expect((seen.r - _portrait.r).abs(), lessThan(.04), reason: '$seen');
      expect((seen.g - _portrait.g).abs(), lessThan(.04), reason: '$seen');
      expect((seen.b - _portrait.b).abs(), lessThan(.04), reason: '$seen');
      handle.dispose();
      await close(tester);
    });

    testWidgets('$what: no logo, our own lettering', (tester) async {
      apple.page = applePage(logo: false);
      await open(tester, page, brightness: brightness);
      await answer(tester);
      expect(_photo, findsOneWidget);
      expect(_logo, findsNothing);
      expect(_name, findsOneWidget);
      await close(tester);
    });

    testWidgets('$what: YouTube shows while Apple\'s picture is on its way, '
        'and nothing goes blank', (tester) async {
      final gate = Completer<bool>();
      ArtistArtImages.debugProvider = (url) {
        if (url.contains('logo')) return MemoryImage(white);
        return _Gated(portrait, gate.future);
      };
      await open(tester, page, brightness: brightness);
      await answer(tester, _data(hero: 'https://img.test/youtube.jpg'));
      expect(find.text('Night Drive'), findsOneWidget,
          reason: 'the page never waits');
      expect(_photo, findsNothing);
      expect(_name, findsOneWidget);
      final under = find.byWidgetPredicate((w) =>
          w.toStringShort().contains(
              page == _m3 ? 'M3CoverImage' : 'DetailHeroPhoto'));
      expect(under, findsWidgets);

      gate.complete(true);
      await work(tester);
      expect(_photo, findsOneWidget);
      expect(under, findsWidgets, reason: 'YouTube\'s stays underneath');
      await close(tester);
    });

    testWidgets('$what: a photo that cannot be had changes nothing',
        (tester) async {
      apple.page = applePage(logo: false);
      final gate = Completer<bool>();
      ArtistArtImages.debugProvider = (_) => _Gated(portrait, gate.future);
      await open(tester, page, brightness: brightness);
      await answer(tester);
      gate.complete(false);
      await work(tester);
      expect(_photo, findsNothing);
      expect(_name, findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('$what: reduced motion, the photo is there at once',
        (tester) async {
      final gate = Completer<bool>();
      ArtistArtImages.debugProvider = (url) {
        if (url.contains('logo')) return MemoryImage(white);
        return _Gated(portrait, gate.future);
      };
      await open(tester, page, brightness: brightness, reduced: true);
      await answer(tester);
      gate.complete(true);
      for (var i = 0; i < 40 && _photo.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(
          tester
              .widget<Opacity>(find
                  .ancestor(of: _photo, matching: find.byType(Opacity))
                  .first)
              .opacity,
          1);
      await close(tester);
    });

    testWidgets('$what: small screen, large text, right to left', (tester) async {
      apple.page = applePage(logo: false);
      apple.artists
        ..clear()
        ..add(const AppleArtist(
            1, 'The Extraordinarily Long Winded Orchestra Collective'));
      await open(tester, page,
          brightness: brightness,
          size: const Size(360, 640),
          textScale: 1.3,
          rtl: true);
      music.artists.last.complete(const ArtistDetailData(
          name: 'The Extraordinarily Long Winded Orchestra Collective',
          heroImageUrl: ''));
      await work(tester, 10);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  for (final (what, turnOff) in <(String, void Function(_Music))>[
    ('the switch off', (m) => m.apple = false),
    ('offline mode', (m) => m.offline = true),
    ('low data mode', (m) => m.lowData = true),
  ]) {
    for (final (theme, page) in const [('Material You', _m3), ('glass', _glass)]) {
      testWidgets('$theme, $what: nothing is asked of Apple', (tester) async {
        turnOff(music);
        await open(tester, page);
        await answer(tester);
        expect(apple.requests, isEmpty);
        expect(_photo, findsNothing);
        await close(tester);
      });
    }
  }

  for (final (theme, page) in const [('Material You', _m3), ('glass', _glass)]) {
    testWidgets('$theme: dark lettering on a dark picture is drawn light',
        (tester) async {
      ArtistArtImages.debugProvider =
          (url) => MemoryImage(url.contains('logo') ? deepRed : portrait);
      await open(tester, page);
      await answer(tester);
      expect(_name, findsNothing);
      final ink = tester.widget<Image>(_logo).color;
      expect(ink!.computeLuminance(), greaterThan(.7));
      await close(tester);
    });

    testWidgets('$theme: a white logo keeps its own colours', (tester) async {
      await open(tester, page);
      await answer(tester);
      expect(tester.widget<Image>(_logo).color, isNull);
      await close(tester);
    });

    testWidgets('$theme: a black box on a dark picture is not used',
        (tester) async {
      ArtistArtImages.debugProvider =
          (url) => MemoryImage(url.contains('logo') ? black : portrait);
      await open(tester, page);
      await answer(tester);
      expect(_photo, findsOneWidget);
      expect(_logo, findsNothing);
      expect(_name, findsOneWidget);
      await close(tester);
    });
  }

  test('a logo needs to be seen against the foot of the picture', () {
    // A white logo: always, under as much shade as the picture asks for.
    final onDark = logoShade(logo: 1, foot: .02, darkPage: false)!;
    final onLight = logoShade(logo: 1, foot: .9, darkPage: false)!;
    expect(onLight, greaterThan(onDark));
    expect(onLight, lessThanOrEqualTo(.85));
    // A black one: only on a light picture, and not where the page shades it.
    expect(logoShade(logo: 0, foot: .8, darkPage: false), 0);
    expect(logoShade(logo: 0, foot: .05, darkPage: false), isNull);
    expect(logoShade(logo: 0, foot: .8, darkPage: true), isNull);
  });

  test('the songs and releases a page names are the proof of who it is', () {
    final titles = artistTitles(ArtistPage(
      topSongs: [detailTrack('a', name: 'Night Drive')],
      shelves: const [
        DetailShelf(title: 'Albums', items: [
          DetailShelfItem(
              title: 'Big Record', subtitle: '', browseId: 'M', imageUrl: '',
              type: 'album'),
        ]),
        DetailShelf(title: 'Fans might also like', items: [
          DetailShelfItem(
              title: 'Somebody Else', subtitle: '', browseId: 'U',
              imageUrl: '', type: 'artist'),
        ]),
      ],
    ));
    expect(titles, containsAll(['Night Drive', 'Record', 'Big Record']));
    expect(titles, isNot(contains('Somebody Else')));
  });

  testWidgets('a page with only its photo keeps the photo', (tester) async {
    late ArtistPage page;
    final load = loadArtistPage(music, artistId: 'UCx', artistName: 'Nova');
    music.artists.last.complete(const ArtistDetailData(
        name: 'Nova', heroImageUrl: 'https://img.test/hero.jpg'));
    await tester.runAsync(() async => page = await load);
    expect(page.image, 'https://img.test/hero.jpg');
  });
}
