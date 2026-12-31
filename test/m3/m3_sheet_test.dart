import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_sheet.dart';

import 'host.dart';

const double _screen = 640;
const double _status = 24;

late Future<String?> _result;

Widget _opener({
  bool expandable = false,
  bool dismissible = true,
  WidgetBuilder? content,
}) =>
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => _result = showM3Sheet<String>(
            context: context,
            expandable: expandable,
            isDismissible: dismissible,
            builder: (context, scroll) => expandable
                ? ListView(
                    controller: scroll,
                    padding: EdgeInsets.zero,
                    children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(height: 48, child: Text('row $i')),
                    ],
                  )
                : content?.call(context) ??
                    SizedBox(
                      height: 200,
                      child: Center(
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop('picked'),
                          child: const Text('pick'),
                        ),
                      ),
                    ),
          ),
          child: const Text('open'),
        ),
      ),
    );

Future<void> _open(
  WidgetTester tester, {
  bool expandable = false,
  bool dismissible = true,
  bool reduced = false,
  WidgetBuilder? content,
  double textScale = 1,
}) async {
  await pumpHost(
      tester,
      _opener(
          expandable: expandable,
          dismissible: dismissible,
          content: content),
      top: _status,
      bottom: 16,
      reduced: reduced,
      textScale: textScale);
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder get _surface => find.byKey(M3Sheet.surfaceKey);

/// The surface on screen, and the radius of its top corners.
(Rect, double) _sheet(WidgetTester tester) {
  final drawn = paintedRRects(tester, _surface).single;
  final rect = drawn.outerRect.shift(tester.getTopLeft(_surface));
  return (rect, drawn.tlRadiusX);
}

Future<void> _drag(WidgetTester tester, Offset from, double dy,
    {Duration over = const Duration(seconds: 1)}) async {
  await tester.timedDragFrom(from, Offset(0, dy), over);
  await tester.pumpAndSettle();
}

Offset _handle(WidgetTester tester) =>
    tester.getCenter(find.byKey(M3Sheet.handleKey));

Future<void> _back(WidgetTester tester, String method,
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

void main() {
  testWidgets('opens at its content height with round top corners and a handle',
      (tester) async {
    await _open(tester);
    final (rect, radius) = _sheet(tester);
    expect(radius, 28);
    expect(find.byKey(M3Sheet.handleKey), findsOneWidget);
    // 200 of content, the handle above it, the system inset below.
    expect(rect.top, inExclusiveRange(_screen - 290, _screen - 230));
    expect(rect.bottom, greaterThanOrEqualTo(_screen));
    expect(tester.getRect(find.text('pick')).bottom,
        lessThanOrEqualTo(_screen - 16));
  });

  testWidgets('returns what the content pops with', (tester) async {
    await _open(tester);
    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();
    expect(await _result, 'picked');
    expect(_surface, findsNothing);
  });

  testWidgets('leaves by sliding, not at once', (tester) async {
    await _open(tester);
    final top = _sheet(tester).$1.top;
    await tester.tapAt(const Offset(180, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(_sheet(tester).$1.top, inExclusiveRange(top + 5, _screen));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
  });

  testWidgets('a short slow drag returns, a long one closes', (tester) async {
    await _open(tester);
    final top = _sheet(tester).$1.top;
    await _drag(tester, _handle(tester), 50);
    expect(_sheet(tester).$1.top, closeTo(top, 0.5));
    await _drag(tester, _handle(tester), 180);
    expect(_surface, findsNothing);
  });

  testWidgets('a flick closes it however short', (tester) async {
    await _open(tester);
    await tester.flingFrom(_handle(tester), const Offset(0, 60), 2000);
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
  });

  testWidgets('keeps the velocity of the finger on the way out',
      (tester) async {
    Future<double> travelled(double speed) async {
      await _open(tester);
      final top = _sheet(tester).$1.top;
      await tester.flingFrom(_handle(tester), const Offset(0, 60), speed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final by = _sheet(tester).$1.top - top;
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      return by;
    }

    final slow = await travelled(900);
    final fast = await travelled(4000);
    expect(fast, greaterThan(slow + 20));
  });

  testWidgets('a sheet that is not dismissible stays', (tester) async {
    await _open(tester, dismissible: false);
    final top = _sheet(tester).$1.top;
    await tester.tapAt(const Offset(180, 100));
    await _drag(tester, _handle(tester), 220);
    expect(_sheet(tester).$1.top, closeTo(top, 0.5));
  });

  testWidgets('the handle is a named button that closes', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    expect(tester.getSemantics(find.byKey(M3Sheet.handleKey)),
        isSemantics(label: 'Close sheet', isButton: true, hasTapAction: true));
    expect(tester.getSize(find.byKey(M3Sheet.handleKey)).height,
        greaterThanOrEqualTo(32));
    await tester.tap(find.byKey(M3Sheet.handleKey));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    semantics.dispose();
  });

  testWidgets('an expandable sheet squares its corners at full height',
      (tester) async {
    await _open(tester, expandable: true);
    var (rect, radius) = _sheet(tester);
    expect(rect.top, closeTo(_screen / 2, 1));
    expect(radius, 28);

    await _drag(tester, _handle(tester), -400);
    (rect, radius) = _sheet(tester);
    expect(rect.top, closeTo(0, 0.5));
    expect(radius, closeTo(0, 0.01));
    // Clear of the status bar.
    expect(tester.getRect(find.byKey(M3Sheet.handleKey)).top,
        greaterThanOrEqualTo(_status));

    await _drag(tester, _handle(tester), 250);
    (rect, radius) = _sheet(tester);
    expect(rect.top, closeTo(_screen / 2, 1));
    expect(radius, 28);
  });

  testWidgets('half open, no row runs through the system buttons',
      (tester) async {
    await _open(tester, expandable: true);
    final paint = tester.widget<CustomPaint>(_surface);
    final box = tester.renderObject<RenderBox>(_surface);
    final top = tester.getTopLeft(_surface).dy;
    final canvas = TestRecordingCanvas();
    paint.foregroundPainter!.paint(canvas, box.size);
    final bar = (canvas.invocations.last.invocation.positionalArguments.first
            as Rect)
        .translate(0, top);
    expect(bar.bottom, closeTo(_screen, 0.5));
    expect(bar.top, closeTo(_screen - 16, 0.5));

    await _drag(tester, _handle(tester), -400);
    expect(tester.widget<CustomPaint>(_surface).foregroundPainter, isNull);
    expect(tester.getRect(find.byType(ListView)).bottom,
        lessThanOrEqualTo(_screen - 16));
  });

  testWidgets('the list grows the sheet first and scrolls only then',
      (tester) async {
    await _open(tester, expandable: true);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    await _drag(tester, const Offset(180, 500), -250);
    expect(_sheet(tester).$1.top, closeTo(0, 0.5));
    expect(scroll.pixels, 0);

    await _drag(tester, const Offset(180, 500), -200);
    expect(scroll.pixels, greaterThan(100));
    expect(_sheet(tester).$1.top, closeTo(0, 0.5));

    // Down: back to the top of the list, then the sheet.
    await _drag(tester, const Offset(180, 100), 500);
    expect(scroll.pixels, 0);
    expect(_sheet(tester).$1.top, greaterThan(100));
  });

  testWidgets('predictive back peeks, cancels and commits', (tester) async {
    await _open(tester);
    final top = _sheet(tester).$1.top;
    await _back(tester, 'startBackGesture');
    await _back(tester, 'updateBackGestureProgress', 0.8);
    final peek = _sheet(tester).$1.top;
    expect(peek, inExclusiveRange(top + 5, top + 80));
    await _back(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(_sheet(tester).$1.top, closeTo(top, 0.5));

    await _back(tester, 'startBackGesture');
    await _back(tester, 'updateBackGestureProgress', 0.8);
    await _back(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('keeps the theme of the place that opened it', (tester) async {
    final amber = ColorScheme.fromSeed(
        seedColor: const Color(0xFF996600), brightness: Brightness.dark);
    await pumpHost(
      tester,
      Builder(
          builder: (context) => Theme(
              data: Theme.of(context).copyWith(colorScheme: amber),
              child: _opener())),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('pick'))).colorScheme.primary,
        amber.primary);
  });

  testWidgets('reduced motion is there at once', (tester) async {
    await pumpHost(tester, _opener(), reduced: true);
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final top = _sheet(tester).$1.top;
    await tester.pumpAndSettle();
    expect(_sheet(tester).$1.top, top);
    expect(tester.getRect(find.text('pick')).bottom, lessThan(_screen));
  });

  testWidgets('long content fits and scrolls at text x1.3', (tester) async {
    await _open(
      tester,
      textScale: 1.3,
      content: (context) => SingleChildScrollView(
        child: Column(
          children: [
            for (var i = 0; i < 30; i++)
              ListTile(title: Text('A rather long option number $i ' * 2)),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byKey(M3Sheet.handleKey)).top,
        greaterThanOrEqualTo(_status));
  });
}
