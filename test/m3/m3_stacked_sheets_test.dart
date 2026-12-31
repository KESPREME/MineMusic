import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_sheet.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

/// A sheet over a sheet: the one behind steps back and dims in step with the one
/// above it.

const _shot = ValueKey('shot');

/// How far the one behind has stepped back when the one above has wholly come.
const _scale = 0.064, _lift = 0.033, _dim = 0.31;

const _w = 400.0, _h = 900.0;

Future<void> _host(
  WidgetTester tester,
  List<double> heights, {
  bool reduced = false,
  Brightness look = Brightness.light,
  double textScale = 1,
  Size size = const Size(_w, _h),
  bool expandFirst = false,
  bool rtl = false,
  List<int>? builds,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = const FakeViewPadding(top: 24)
    ..viewPadding = const FakeViewPadding(top: 24);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduced);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  void open(BuildContext context, int i) => showM3Sheet<void>(
        context: context,
        label: 'Sheet $i',
        expandable: expandFirst && i == 0,
        initialFraction: 0.5,
        builder: (context, scroll) {
          if (i == 0) builds?.add(i);
          return SizedBox(
            height: heights[i],
            child: Column(children: [
              TextButton(
                onPressed: i + 1 < heights.length
                    ? () => open(context, i + 1)
                    : null,
                child: Text('next $i'),
              ),
            ]),
          );
        },
      );

  await tester.pumpWidget(MaterialApp(
    theme: M3Theme.build(
        scheme: schemeFromSeed(M3Color.fallbackSeed, look), black: false),
    builder: (context, child) => Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: RepaintBoundary(key: _shot, child: child!),
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
              onPressed: () => open(context, 0), child: const Text('open')),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Rect _sheet(WidgetTester tester, int i) =>
    tester.getRect(find.byKey(M3Sheet.surfaceKey).at(i));

Finder get _sheets => find.byKey(M3Sheet.surfaceKey);

Future<void> _next(WidgetTester tester, int i) async {
  await tester.tap(find.text('next $i'));
  await tester.pumpAndSettle();
}

/// The red channel of the pixel at [at], as drawn.
Future<double> _pixel(WidgetTester tester, Offset at) async {
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  var red = 0.0;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = (await image.toByteData())!;
    red = data
        .getUint8((at.dy.round() * image.width + at.dx.round()) * 4)
        .toDouble();
    image.dispose();
  });
  return red;
}

/// A spot on the lower sheet's plain surface, clear of its content and of any
/// sheet of the usual height above it.
Offset _bare(Rect sheet) => Offset(sheet.left + 40, sheet.top + 70);

Future<void> _gesture(WidgetTester tester, String method,
    [double progress = 0]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(MethodCall(
      method,
      method.startsWith('start') || method.startsWith('update')
          ? {
              'touchOffset': [5.0, 300.0],
              'progress': progress,
              'swipeEdge': 0,
            }
          : null,
    )),
    (_) {},
  );
  await tester.pump();
}

/// The lower sheet's place when [p] of the upper one is showing.
void _expectStep(Rect now, Rect rest, double p, {String? reason}) {
  expect(now.width, closeTo(rest.width * (1 - _scale * p), 0.7),
      reason: reason);
  expect(now.top, closeTo(rest.top - _lift * _w * p, 0.7), reason: reason);
  expect(now.center.dx, closeTo(rest.center.dx, 0.5), reason: reason);
}

/// How much of the sheet [i] is on the screen.
double _showing(WidgetTester tester, int i, {double floor = _h}) {
  final r = _sheet(tester, i);
  return ((floor - r.top) / r.height).clamp(0.0, 1.0);
}

void main() {
  testWidgets('the sheet behind steps back and dims, under one scrim',
      (tester) async {
    await _host(tester, [500, 200]);
    final rest = _sheet(tester, 0);
    final spot = _bare(rest);
    final before = await _pixel(tester, spot);
    final page = await _pixel(tester, const Offset(200, 60));

    await _next(tester, 0);
    _expectStep(_sheet(tester, 0), rest, 1);
    expect(await _pixel(tester, spot), closeTo(before * (1 - _dim), 3));
    expect(await _pixel(tester, const Offset(200, 60)), closeTo(page, 1),
        reason: 'the page must not be darkened twice');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_sheets, findsOneWidget);
    expect(_sheet(tester, 0), rest);
    expect(await _pixel(tester, spot), closeTo(before, 1));
  });

  testWidgets('on a light page the sheet behind still shows its edge',
      (tester) async {
    debugDisableShadows = false;
    try {
      await _host(tester, [500, 200]);
      await _next(tester, 0);
      final top = _sheet(tester, 0).top;
      final page = await _pixel(tester, const Offset(200, 60));
      expect(await _pixel(tester, Offset(200, top - 3)), lessThan(page - 4));
    } finally {
      debugDisableShadows = true;
    }
  });

  testWidgets('it follows the one above on the way in', (tester) async {
    await _host(tester, [500, 200]);
    final rest = _sheet(tester, 0);
    await tester.tap(find.text('next 0'));
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 20; i++) {
      final p = _showing(tester, 1);
      seen.add(p);
      _expectStep(_sheet(tester, 0), rest, p, reason: 'frame $i, $p showing');
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(seen.first, 0);
    expect(seen.where((p) => p > 0.2 && p < 0.8), isNotEmpty);
    expect(seen.last, closeTo(1, 0.01));
  });

  testWidgets('it follows a drag down, held half way', (tester) async {
    await _host(tester, [500, 200]);
    final rest = _sheet(tester, 0);
    final spot = _bare(rest);
    final before = await _pixel(tester, spot);
    await _next(tester, 0);
    final upper = _sheet(tester, 1);

    final drag = await tester.startGesture(upper.topCenter + const Offset(0, 24));
    await drag.moveBy(const Offset(0, 24));
    await drag.moveBy(Offset(0, upper.height / 2));
    await tester.pump();
    final p = _showing(tester, 1);
    expect(p, closeTo(0.5, 0.1));
    _expectStep(_sheet(tester, 0), rest, p);
    expect(await _pixel(tester, spot), closeTo(before * (1 - _dim * p), 4));

    await drag.moveBy(Offset(0, -upper.height));
    await drag.up();
    await tester.pumpAndSettle();
    _expectStep(_sheet(tester, 0), rest, 1);
  });

  testWidgets('it follows the back gesture', (tester) async {
    await _host(tester, [500, 200]);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);

    await _gesture(tester, 'startBackGesture');
    await _gesture(tester, 'updateBackGestureProgress', 1);
    final p = _showing(tester, 1);
    expect(p, closeTo(0.9, 0.01));
    _expectStep(_sheet(tester, 0), rest, p);
    await _gesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    _expectStep(_sheet(tester, 0), rest, 1);

    await _gesture(tester, 'startBackGesture');
    await _gesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(_sheets, findsOneWidget);
    expect(_sheet(tester, 0), rest);
  });

  testWidgets('a tap on the dimmed part, or on the sheet behind, closes one',
      (tester) async {
    await _host(tester, [500, 200]);
    final rest = _sheet(tester, 0);
    for (final at in [const Offset(200, 60), _bare(rest)]) {
      await _next(tester, 0);
      expect(_sheets, findsNWidgets(2));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(_sheets, findsOneWidget);
      expect(_sheet(tester, 0), rest);
    }
  });

  testWidgets('the sheet behind is out of a screen reader\'s reach',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _host(tester, [500, 200]);
    expect(find.semantics.byLabel('next 0'), findsOne);
    await _next(tester, 0);
    expect(find.semantics.byLabel('next 0'), findsNothing);
    expect(find.semantics.byLabel('next 1'), findsOne);
    handle.dispose();
  });

  testWidgets('with reduced motion it only dims', (tester) async {
    await _host(tester, [500, 200], reduced: true);
    final rest = _sheet(tester, 0);
    final spot = _bare(rest);
    final before = await _pixel(tester, spot);
    final page = await _pixel(tester, const Offset(200, 60));
    await _next(tester, 0);
    expect(_sheet(tester, 0), rest);
    expect(await _pixel(tester, spot), closeTo(before * (1 - _dim), 3));
    expect(await _pixel(tester, const Offset(200, 60)), closeTo(page, 1));
  });

  testWidgets('dark: it dims there too', (tester) async {
    await _host(tester, [500, 200], look: Brightness.dark);
    final spot = _bare(_sheet(tester, 0));
    final before = await _pixel(tester, spot);
    final page = await _pixel(tester, const Offset(200, 60));
    await _next(tester, 0);
    expect(await _pixel(tester, spot), closeTo(before * (1 - _dim), 2));
    expect(await _pixel(tester, const Offset(200, 60)), closeTo(page, 1));
  });

  testWidgets('under a taller one its edge still shows above', (tester) async {
    await _host(tester, [200, 500]);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);
    expect(_sheet(tester, 0).top,
        closeTo(_sheet(tester, 1).top - _lift * _w, 0.7));
    expect(_sheet(tester, 0).width, closeTo(rest.width * (1 - _scale), 0.7));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_sheet(tester, 0), rest);
  });

  testWidgets('no half title above one a little shorter', (tester) async {
    for (final (lower, whole) in [(320.0, false), (380.0, false), (430.0, true)]) {
      await _host(tester, [lower, 300]);
      final rest = _sheet(tester, 0);
      await _next(tester, 0);
      final upper = _sheet(tester, 1).top;
      expect(_sheet(tester, 0).top,
          closeTo((whole ? rest.top : upper) - _lift * _w, 0.7),
          reason: '$lower');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_sheet(tester, 0), rest);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('with no room above the taller one it is simply covered',
      (tester) async {
    await _host(tester, [200, 2000]);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);
    expect(_sheet(tester, 1).top, closeTo(24, 0.5));
    _expectStep(_sheet(tester, 0), rest, 1);
  });

  testWidgets('never more than two steps', (tester) async {
    await _host(tester, [600, 450, 300, 150]);
    final rest = _sheet(tester, 0);
    final spot = _bare(rest);
    final before = await _pixel(tester, spot);
    await _next(tester, 0);
    final second = _sheet(tester, 1);
    await _next(tester, 1);
    expect(_sheet(tester, 0).width, closeTo(rest.width * (1 - 2 * _scale), 1));
    expect(_sheet(tester, 1).width, closeTo(second.width * (1 - _scale), 0.7));
    final twice = _sheet(tester, 0);
    await _next(tester, 2);
    expect(_sheet(tester, 0).width, closeTo(twice.width, 0.7));
    expect(_sheet(tester, 1).width, closeTo(second.width * (1 - 2 * _scale), 1));
    expect(await _pixel(tester, _bare(twice)),
        closeTo(before * (1 - _dim) * (1 - _dim), 4));
  });

  testWidgets('a half open one steps back from where it is', (tester) async {
    await _host(tester, [900, 200], expandFirst: true);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);
    _expectStep(_sheet(tester, 0), rest, 1);
  });

  testWidgets('a keyboard under the upper one does not move the one behind',
      (tester) async {
    await _host(tester, [500, 300]);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);
    final stepped = _sheet(tester, 0);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(_sheet(tester, 1).bottom, closeTo(_h - 300, 0.5));
    final now = _sheet(tester, 0);
    expect(now.size, stepped.size);
    expect(now.top,
        closeTo(_sheet(tester, 1).top - _lift * _w, 0.7),
        reason: 'the upper one rose above it');
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(_sheet(tester, 0), stepped);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_sheet(tester, 0), rest);
  });

  testWidgets('the one behind is moved, not built again', (tester) async {
    final builds = <int>[];
    await _host(tester, [500, 200], builds: builds);
    builds.clear();
    await _next(tester, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(builds, isEmpty);
  });

  testWidgets('360x640 with large text', (tester) async {
    await _host(tester, [380, 300],
        size: const Size(360, 640), textScale: 1.3);
    await _next(tester, 0);
    expect(tester.takeException(), isNull);
    // Taller by less than its own title: down to an edge.
    expect(_sheet(tester, 0).top,
        closeTo(_sheet(tester, 1).top - _lift * 360, 0.7));
  });

  testWidgets('360x640 with large text, right to left', (tester) async {
    await _host(tester, [400, 300],
        size: const Size(360, 640), textScale: 1.3, rtl: true);
    final rest = _sheet(tester, 0);
    await _next(tester, 0);
    expect(tester.takeException(), isNull);
    expect(_sheet(tester, 0).width, closeTo(rest.width * (1 - _scale), 0.7));
    expect(_sheet(tester, 0).center.dx, closeTo(rest.center.dx, 0.5));
  });
}
