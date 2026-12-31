import 'dart:io' as io;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/widgets/dock_flight.dart';
import 'package:music_streaming_app/widgets/liquid_glass_nav_bar.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

import 'support/flight_scene.dart';

/// The slide from the open player into the pill, frame by frame, on the real
/// overlay and the real player: one sheet, one title, one cover, and nothing
/// that stops, jumps or turns the wrong way.

const _dt = Duration(milliseconds: 16);
const _song = 'Borderline';

RenderDockSurface? _sheet(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderDockSurface>().firstOrNull;

RenderDockFlight? _flight(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderDockFlight>().firstOrNull;

/// The sheet in flight, or null at either end.
DockFrame? _frame(WidgetTester tester) => _sheet(tester)?.frame;

/// Where the sheet's top is: the pill's once the player has gone.
double _top(WidgetTester tester) => _sheet(tester)?.drop ?? PlayerDock.instance.pillRect()!.top;

Offset _pillCentre(WidgetTester tester) => PlayerDock.instance.pillRect()!.center;

double _textScale(WidgetTester tester) => tester.platformDispatcher.textScaleFactor;

DockDrawn? _title(WidgetTester tester, [String song = _song]) => _flight(tester)
    ?.drawn
    .where((d) => d.painter.text!.toPlainText() == song)
    .singleOrNull;

/// The real paragraphs reading [song] that would be painted.
int _realTitles(WidgetTester tester, String song) {
  var count = 0;
  // A set: the finder lists a render object once for every widget over it.
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>().toSet()) {
    if (p.text.toPlainText() != song) continue;
    var hidden = false;
    for (RenderObject? o = p.parent; o != null; o = o.parent) {
      if (o is RenderDockGate && o.hidden) hidden = true;
      if (o is RenderDockSurface && (o.frame?.playerHidden ?? false)) hidden = true;
    }
    if (!hidden) count++;
  }
  return count;
}

/// The paragraphs of a drawn line, on screen.
Rect _rectOf(DockDrawn d) {
  final height = d.painter.height * d.line.scale;
  return Rect.fromLTWH(
      d.line.anchor.dx, d.line.anchor.dy - height / 2, d.painter.width * d.line.scale, height);
}

/// Mid-flight there is one cover, on the sheet, and at most one title, clear of
/// it: the travelling ones.
void _expectOneOfEach(WidgetTester tester, {String song = _song}) {
  final f = _frame(tester);
  if (f == null) return;
  final flight = _flight(tester)!;
  final why = 'c=${f.c}';
  expect(flight.child, isNotNull, reason: 'the travelling cover');
  expect(f.cover.left, greaterThanOrEqualTo(f.surface.left - 0.01), reason: why);
  expect(f.cover.top, greaterThanOrEqualTo(f.surface.top - 0.01), reason: why);
  expect(f.cover.right, lessThanOrEqualTo(f.surface.right + 0.01), reason: why);
  expect(f.cover.bottom, lessThanOrEqualTo(f.surface.bottom + 0.01), reason: why);
  for (final d in flight.drawn) {
    expect(_rectOf(d).deflate(0.5).overlaps(f.cover), isFalse,
        reason: '$why: ${d.painter.text!.toPlainText()} ${_rectOf(d)} over ${f.cover}');
  }
  expect(flight.drawn.where((d) => d.painter.text!.toPlainText() == song).length,
      lessThanOrEqualTo(1), reason: why);
  expect(_realTitles(tester, song), 0, reason: 'no second title');
  final gates = tester.allRenderObjects.whereType<RenderDockGate>().toSet();
  // The player's artwork and the pill's cover are both put aside.
  expect(gates.where((g) => g.hidden).length, greaterThanOrEqualTo(5));
}

/// One title is there on every frame but the few between the player's words
/// leaving and the pill's coming in.
void _expectTitled(WidgetTester tester) {
  final f = _frame(tester);
  if (f == null || (f.c >= kDockWordsOutTo - 0.01 && f.c <= kDockWordsInFrom + 0.01)) return;
  expect(_title(tester), isNotNull, reason: 'c=${f.c}');
}

Future<void> _settle(WidgetTester tester, [int frames = 90]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(_dt);
  }
}

Future<void> _open(WidgetTester tester) async {
  await tester.tapAt(_pillCentre(tester));
  await _settle(tester);
  expect(_sheet(tester)!.drop, 0, reason: 'open');
  expect(_frame(tester), isNull);
}

/// A finger on the player, moved in steps of [step] dp a frame.
class _Finger {
  _Finger(this.tester, this.gesture);

  static Future<_Finger> down(WidgetTester tester, Offset at) async =>
      _Finger(tester, await tester.startGesture(at));

  final WidgetTester tester;
  final TestGesture gesture;
  Duration _time = Duration.zero;

  Future<void> move(double dy) async {
    _time += _dt;
    await gesture.moveBy(Offset(0, dy), timeStamp: _time);
    await tester.pump(_dt);
  }

  Future<void> up() async => gesture.up(timeStamp: _time);
}

/// Records every frame of a flight and checks it only goes one way.
class _Track {
  _Track(this.tester);

  final WidgetTester tester;
  DockFrame? last;
  int frames = 0;

  /// [closing]: the direction everything has to move in.
  void sample({required bool closing}) {
    final f = _frame(tester);
    if (f == null) return;
    frames++;
    _expectOneOfEach(tester);
    final pill = PlayerDock.instance.pillRect()!;
    expect(f.surface.top, inInclusiveRange(0, pill.top + 0.001), reason: 'no overshoot');
    expect(f.surface.bottom, greaterThanOrEqualTo(pill.bottom - 0.001));
    final before = last;
    if (before != null) {
      final way = closing ? 1.0 : -1.0;
      expect((f.surface.top - before.surface.top) * way, greaterThanOrEqualTo(-1e-6));
      expect((before.surface.height - f.surface.height) * way, greaterThanOrEqualTo(-1e-6));
      expect((f.radius - before.radius) * way, greaterThanOrEqualTo(-1e-6));
      expect((f.cover.top - before.cover.top) * way, greaterThanOrEqualTo(-1e-6));
      expect((before.cover.width - f.cover.width) * way, greaterThanOrEqualTo(-1e-6));
    }
    last = f;
  }
}

/// The last frame of a flight that landed on the pill is the pill.
void _expectLandsOnPill(WidgetTester tester, DockFrame last, Offset title, double titleSize) {
  final pill = PlayerDock.instance.pillRect()!;
  final cover = PlayerDock.instance.miniRect()!;
  final words = PlayerDock.instance.texts(DockSlot.miniWords).first;
  for (final (a, b) in [(last.surface, pill), (last.cover, cover)]) {
    expect(a.left, closeTo(b.left, 0.5));
    expect(a.top, closeTo(b.top, 0.5));
    expect(a.right, closeTo(b.right, 0.5));
    expect(a.bottom, closeTo(b.bottom, 0.5));
  }
  expect(last.radius, closeTo(kDockPillRadius, 0.5));
  expect(title.dx, closeTo(words.rect.left, 0.5));
  expect(title.dy, closeTo(words.rect.center.dy, 0.5));
  expect(titleSize, closeTo(words.fontSize, 0.1));
}

/// Drags down [steps] frames of [step] dp, lets go, and follows to the rest.
Future<void> _dragAndRelease(WidgetTester tester,
    {required double step, required int steps, required bool closes}) async {
  final travel = PlayerDock.instance.pillRect()!.top;
  final finger = await _Finger.down(tester, const Offset(200, 120));
  final track = _Track(tester);
  // Past the touch slop.
  await finger.move(20);
  await finger.move(step);
  var top = _top(tester);
  for (var i = 0; i < steps; i++) {
    await finger.move(step);
    // (Near the end the sheet runs ahead a little, to ease into the pill.)
    if (_frame(tester)!.c <= kDockEaseInFrom) {
      expect(_top(tester) - top, closeTo(step, 0.01), reason: 'the sheet is under the finger');
    }
    top = _top(tester);
    track.sample(closing: true);
  }
  await finger.up();

  // The spring carries on from here at the finger's speed: the same curve, seeded
  // with it, from the first frame.
  final from = 1 - _frame(tester)!.c;
  final rate = math.sqrt(Motion.panelSpring.stiffness / Motion.panelSpring.mass);
  // Held to what a critically damped spring can take without crossing an end.
  final velocity = (-(step / (_dt.inMicroseconds / 1e6)) / travel)
      .clamp(-rate * from, rate * (1 - from));
  final spring = SpringSimulation(Motion.panelSpring, from, closes ? 0 : 1, velocity);
  await tester.pump();
  await tester.pump(_dt);
  expect(1 - _frame(tester)!.c, closeTo(spring.x(0.016), 0.004));
  // With room to spare the finger's speed is kept; close to the end it is eased
  // to what lands on it.
  if (closes && step / _dt.inMicroseconds * 1e6 / travel < rate * from) {
    expect(_top(tester) - top, greaterThan(step * 0.8), reason: 'no dead stop at release');
  } else if (closes) {
    expect(_top(tester) - top, greaterThan(0));
  }

  var title = Offset.zero;
  var size = 0.0;
  var turned = !closes;
  var lastDelta = _top(tester) - top;
  var lastTop = _top(tester);
  for (var i = 0; i < 90 && _sheet(tester) != null; i++) {
    final d = _title(tester);
    if (d != null) {
      title = d.line.anchor;
      size = d.painter.text!.style!.fontSize! * d.line.scale;
    }
    if (closes) {
      track.sample(closing: true);
    } else {
      _expectOneOfEach(tester);
    }
    await tester.pump(_dt);
    final now = _sheet(tester)?.drop;
    if (now == null) break;
    final delta = now - lastTop;
    // No step in speed beyond what the spring itself can add in a frame.
    expect((delta - lastDelta).abs(), lessThan(travel * 0.06));
    if (!turned && delta < 0) turned = true;
    lastTop = now;
    lastDelta = delta;
  }
  await _settle(tester);
  if (closes) {
    expect(_sheet(tester), isNull, reason: 'the player is gone');
    expect(PlayerDock.instance.docking, isFalse, reason: 'the pill is itself again');
    expect(_realTitles(tester, _song), 1);
    _expectLandsOnPill(tester, track.last!, title, size);
  } else {
    expect(turned, isTrue);
    expect(_sheet(tester)!.drop, 0);
    expect(PlayerDock.instance.docking, isFalse);
  }
}

void main() {
  late io.Directory dir;
  setUpAll(() => dir = setUpFlightScene());
  tearDownAll(() => tearDownFlightScene(dir));

  group('drag and release', () {
    testWidgets('slowly, past half way', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      await _dragAndRelease(tester, step: 4, steps: 120, closes: true);
    });

    testWidgets('a flick', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      await _dragAndRelease(tester, step: 30, steps: 6, closes: true);
    });

    testWidgets('a flick from nearly there lands without crossing the pill', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      await _dragAndRelease(tester, step: 70, steps: 9, closes: true);
    });

    testWidgets('short and slow goes back up', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      await _dragAndRelease(tester, step: 4, steps: 40, closes: false);
    });

    testWidgets('a drag the system takes away goes back where it came from', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      final finger = await _Finger.down(tester, const Offset(200, 120));
      await finger.move(20);
      for (var i = 0; i < 20; i++) {
        await finger.move(30);
      }
      expect(_frame(tester)!.c, greaterThan(0.5));
      await finger.gesture.cancel();
      await _settle(tester);
      expect(_sheet(tester)!.drop, 0, reason: 'open again, though past half way');
    });

    testWidgets('caught again on its way, it does not jump', (tester) async {
      await mountFlightScene(tester);
      await _open(tester);
      final finger = await _Finger.down(tester, const Offset(200, 120));
      await finger.move(20);
      for (var i = 0; i < 6; i++) {
        await finger.move(30);
      }
      await finger.up();
      await _settle(tester, 3);
      final held = _top(tester);
      expect(_frame(tester)!.inert, isFalse);
      final again = await _Finger.down(tester, Offset(200, held + 120));
      await tester.pump(_dt);
      await again.move(-20); // past the touch slop: caught
      final caught = _top(tester);
      expect(caught, greaterThanOrEqualTo(held));
      expect(caught - held, lessThan(PlayerDock.instance.pillRect()!.top * 0.12));
      await tester.pump(_dt);
      expect(_top(tester), closeTo(caught, 0.01), reason: 'the finger owns it now');
      await again.move(-10);
      expect(_top(tester), closeTo(caught - 10, 0.01));
      _expectOneOfEach(tester);
      await again.up();
      await _settle(tester);
    });
  });

  group('turned round mid-flight', () {
    /// Flicks the open player down and runs until the sheet is [at] of the way.
    Future<double> closeUntil(WidgetTester tester, double at) async {
      final finger = await _Finger.down(tester, const Offset(200, 120));
      await finger.move(20);
      for (var i = 0; i < 3; i++) {
        await finger.move(40);
      }
      await finger.up();
      await tester.pump();
      var top = _top(tester);
      var delta = 0.0;
      while (_frame(tester)!.c < at) {
        await tester.pump(_dt);
        delta = _top(tester) - top;
        top = _top(tester);
      }
      return delta;
    }

    /// The first frames after a turn: still going the old way, then round.
    Future<void> expectCarriesOn(WidgetTester tester, double delta) async {
      final travel = PlayerDock.instance.pillRect()!.top;
      var top = _top(tester);
      var last = delta;
      await tester.pump();
      for (var i = 0; i < 90 && _frame(tester) != null; i++) {
        await tester.pump(_dt);
        final next = _top(tester) - top;
        if (i == 0) expect(next, greaterThan(0), reason: 'momentum is carried into the turn');
        expect((next - last).abs(), lessThan(travel * 0.06));
        expect(_top(tester), inInclusiveRange(0, travel + 0.001));
        _expectOneOfEach(tester);
        top = _top(tester);
        last = next;
      }
      await _settle(tester);
      expect(_sheet(tester)!.drop, 0, reason: 'open again');
    }

    testWidgets('a tap on the pill under the fading sheet reopens it', (tester) async {
      final scene = await mountFlightScene(tester);
      await _open(tester);
      final delta = await closeUntil(tester, 0.55);
      expect(_frame(tester)!.inert, isTrue);
      await tester.tapAt(_pillCentre(tester));
      expect(scene.provider.isPlayerExpanded, isTrue, reason: 'the pill got the tap');
      await expectCarriesOn(tester, delta);
    });

    testWidgets('the provider opening it again', (tester) async {
      final scene = await mountFlightScene(tester);
      await _open(tester);
      final delta = await closeUntil(tester, 0.6);
      scene.provider.setPlayerExpanded(true);
      await expectCarriesOn(tester, delta);
    });

    testWidgets('back closes, and the pill reopens on the same path', (tester) async {
      final scene = await mountFlightScene(tester);
      await _open(tester);
      await tester.binding.handlePopRoute();
      expect(scene.provider.isPlayerExpanded, isFalse);
      final track = _Track(tester);
      for (var i = 0; i < 90; i++) {
        await tester.pump(_dt);
        track.sample(closing: true);
      }
      expect(_sheet(tester), isNull);
      expect(track.frames, greaterThan(20));

      await tester.tapAt(_pillCentre(tester));
      final up = _Track(tester);
      for (var i = 0; i < 90; i++) {
        await tester.pump(_dt);
        up.sample(closing: false);
      }
      expect(up.frames, greaterThan(20));
      expect(_sheet(tester)!.drop, 0);
    });

    testWidgets('a new song mid-flight carries on from the same place', (tester) async {
      final scene = await mountFlightScene(tester);
      await _open(tester);
      await closeUntil(tester, 0.4);
      final top = _top(tester);
      scene.changeTrack('Elephant');
      await tester.pump();
      expect(_top(tester), closeTo(top, 0.01));
      var arrived = false;
      for (var i = 0; i < 90 && _frame(tester) != null; i++) {
        await tester.pump(_dt);
        if (_frame(tester) == null) break;
        // The old name leaves as it does at rest, then the new one; never both.
        final old = _title(tester), next = _title(tester, 'Elephant');
        expect([old, next].nonNulls.length, lessThanOrEqualTo(1));
        if (next != null) arrived = true;
        if (arrived) expect(old, isNull);
      }
      expect(arrived, isTrue, reason: 'the flight carries the new song');
      await _settle(tester);
      expect(_sheet(tester), isNull);
      expect(_realTitles(tester, 'Elephant'), 1);
    });
  });

  testWidgets('nothing in the player is laid out during the slide', (tester) async {
    await mountFlightScene(tester);
    await _open(tester);
    final finger = await _Finger.down(tester, const Offset(200, 120));
    await finger.move(20);
    await finger.move(10);

    // Every render object of the player, by name.
    final player = <String>{};
    void collect(RenderObject o) {
      player.add(describeIdentity(o));
      o.visitChildren(collect);
    }

    collect(_sheet(tester)!.child!);
    expect(player.length, greaterThan(100));

    final laidOut = <String>[];
    Iterable<String> ofThePlayer() => laidOut.where((line) => player.any(line.contains));
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => laidOut.add(message ?? '');
    debugPrintLayouts = true;
    var dragging = const <String>[];
    var settling = const <String>[];
    try {
      for (var i = 0; i < 12; i++) {
        await finger.move(30);
      }
      dragging = ofThePlayer().toList();
      await finger.up();
      // The release tells the provider the player is closing, and the player
      // hears it once. The frames of the slide itself follow.
      await tester.pump();
      await tester.pump(_dt);
      laidOut.clear();
      for (var i = 0; i < 40 && _frame(tester) != null; i++) {
        await tester.pump(_dt);
      }
      settling = ofThePlayer().toList();
    } finally {
      debugPrintLayouts = false;
      debugPrint = print;
    }
    expect(dragging, isEmpty);
    expect(settling, isEmpty);
    await _settle(tester);
  });

  testWidgets('a swipe up on the pill runs the same path backwards', (tester) async {
    await mountFlightScene(tester);
    final finger = await _Finger.down(tester, _pillCentre(tester));
    final track = _Track(tester);
    final pill = PlayerDock.instance.pillRect()!;
    await finger.move(-20);
    for (var i = 0; i < 12; i++) {
      await finger.move(-30);
      // Before the player is measured it is off the screen; never a sliver of
      // it under the pill that then jumps up.
      final drop = _sheet(tester)!.drop;
      expect(drop >= flightSceneSize.height || drop <= pill.top, isTrue, reason: 'drop $drop');
      track.sample(closing: false);
    }
    await finger.up();
    for (var i = 0; i < 90; i++) {
      await tester.pump(_dt);
      track.sample(closing: false);
    }
    expect(track.frames, greaterThan(15));
    expect(_sheet(tester)!.drop, 0);
  });

  testWidgets('the pill beside the minimized tab bar is landed on too', (tester) async {
    await mountFlightScene(tester);
    final wide = PlayerDock.instance.pillRect()!;
    tester.widget<LiquidGlassNavBar>(find.byType(LiquidGlassNavBar)).minimizeController!.minimize();
    await _settle(tester, 60);
    final inline = PlayerDock.instance.pillRect()!;
    expect(inline.width, lessThan(wide.width), reason: 'the bar minimized');
    await _open(tester);
    await _dragAndRelease(tester, step: 30, steps: 8, closes: true);
  });

  testWidgets('reduce motion keeps the plain slide', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await mountFlightScene(tester);
    await tester.tapAt(_pillCentre(tester));
    await _settle(tester);
    final finger = await _Finger.down(tester, const Offset(200, 120));
    await finger.move(20);
    for (var i = 0; i < 6; i++) {
      await finger.move(30);
    }
    expect(_frame(tester), isNull);
    expect(_flight(tester), isNull);
    expect(PlayerDock.instance.docking, isFalse);
    await finger.up();
    await _settle(tester);
  });

  /// Closes the open player by itself and checks every frame down to the pill.
  Future<List<double>> close(WidgetTester tester, FlightScene scene,
      {bool titled = false}) async {
    scene.provider.setPlayerExpanded(false);
    final track = _Track(tester);
    final coverage = <double>[];
    var title = Offset.zero;
    var size = 0.0;
    for (var i = 0; i < 90; i++) {
      await tester.pump(_dt);
      final f = _frame(tester);
      if (f == null) continue;
      track.sample(closing: true);
      if (titled) _expectTitled(tester);
      if (f.c >= 0.3 && f.c <= 0.9) coverage.add(f.cover.height / f.surface.height);
      final d = _title(tester);
      if (d != null) {
        title = d.line.anchor;
        size = d.painter.text!.style!.fontSize! * d.line.scale * _textScale(tester);
      }
    }
    expect(_sheet(tester), isNull);
    expect(track.frames, greaterThan(15));
    _expectLandsOnPill(tester, track.last!, title, size);
    return coverage;
  }

  testWidgets('the cover goes on filling the sheet, and a title is all but always there',
      (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    final coverage = await close(tester, scene, titled: true);
    expect(coverage, isNotEmpty);
    expect(coverage.reduce(math.min), greaterThanOrEqualTo(0.45));
  });

  testWidgets('the sheet is painted whole behind them until it is the pill', (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    scene.provider.setPlayerExpanded(false);
    var checked = 0;
    for (var i = 0; i < 90; i++) {
      await tester.pump(_dt);
      final f = _frame(tester);
      if (f == null || f.washAlpha <= 0) continue;
      checked++;
      final whole = RRect.fromRectAndRadius(f.surface, Radius.circular(f.radius));
      expect(_sheet(tester),
          paints..something((method, args) => method == #drawRRect && args.first == whole));
    }
    expect(checked, greaterThan(10));
  });

  testWidgets('from the lyrics header the same rules hold', (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
    await _settle(tester);
    expect(PlayerDock.instance.artRect()!.width, lessThan(100), reason: 'the header docks');
    await close(tester, scene, titled: true);
  });

  testWidgets('a short screen', (tester) async {
    final scene = await mountFlightScene(tester, size: const Size(360, 640));
    await _open(tester);
    await close(tester, scene);
  });

  testWidgets('landscape', (tester) async {
    final scene = await mountFlightScene(tester, size: const Size(900, 420));
    await _open(tester);
    await close(tester, scene);
  });

  testWidgets('large text', (tester) async {
    // Much above this the pill's own two lines no longer fit its 52dp, at rest.
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final scene = await mountFlightScene(tester);
    await _open(tester);
    await close(tester, scene);
  });

  /// Closes the open player by itself until the slide is [c] of the way.
  Future<void> closeTo_(WidgetTester tester, FlightScene scene, double c) async {
    scene.provider.setPlayerExpanded(false);
    await tester.pump();
    for (var i = 0; i < 120 && (_frame(tester)?.c ?? 0) < c; i++) {
      await tester.pump(_dt);
    }
    expect(_frame(tester)!.c, greaterThanOrEqualTo(c));
  }

  /// Where the pill's transport buttons are, left to right.
  List<Offset> buttons() =>
      [for (final glyph in PlayerDock.instance.texts(DockSlot.miniControls)) glyph.rect.center];

  testWidgets('a transport button that cannot be seen yet does not act: the tap reopens',
      (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    expect(buttons(), hasLength(3));
    for (var button = 0; button < 3; button++) {
      await closeTo_(tester, scene, 0.6);
      await tester.tapAt(buttons()[button]);
      expect(scene.asked, isEmpty, reason: 'button $button');
      expect(scene.provider.isPlayerExpanded, isTrue, reason: 'the pill took the tap');
      await _settle(tester);
    }
  });

  testWidgets('once the buttons are where they are drawn, they act', (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    await closeTo_(tester, scene, 0.995);
    await tester.tapAt(buttons().last);
    expect(scene.asked, ['next']);
    expect(scene.provider.isPlayerExpanded, isFalse);
    await _settle(tester);
    await tester.tapAt(buttons().first);
    expect(scene.asked, ['next', 'previous'], reason: 'and at rest');
  });

  /// A finger that has pulled the open player down and stopped there.
  Future<_Finger> held(WidgetTester tester) async {
    final finger = await _Finger.down(tester, const Offset(200, 120));
    await finger.move(20);
    for (var i = 0; i < 8; i++) {
      await finger.move(30);
    }
    return finger;
  }

  testWidgets('a finger holding still through a change of song shows the new one', (tester) async {
    final scene = await mountFlightScene(tester);
    await _open(tester);
    final finger = await held(tester);
    final at = _title(tester)!.line.anchor;
    scene.changeTrack('Elephant');
    await _settle(tester, 60);
    expect(_title(tester), isNull);
    expect(_title(tester, 'Elephant'), isNotNull);
    // In its place, not caught half way up from under it.
    expect(_title(tester, 'Elephant')!.line.anchor.dy, closeTo(at.dy, 0.5));
    final artist = _flight(tester)!.drawn
        .singleWhere((d) => d.painter.text!.toPlainText() == 'Tame Impala');
    expect(artist.line.anchor.dy - _title(tester, 'Elephant')!.line.anchor.dy, closeTo(23, 6));
    await finger.up();
    await _settle(tester);
  });

  testWidgets('a finger holding still through a rotation has the new shape', (tester) async {
    await mountFlightScene(tester);
    await _open(tester);
    final finger = await held(tester);
    tester.view.physicalSize = const Size(900, 420);
    await _settle(tester, 30);
    final f = _frame(tester)!;
    final pill = PlayerDock.instance.pillRect()!;
    expect(pill.right, greaterThan(500), reason: 'the pill took the new width');
    expect(f.surface.top, closeTo(f.c * pill.top, 0.5));
    expect(f.surface.right, closeTo(900 + (pill.right - 900) * f.c * f.c, 0.5));
    await finger.up();
    await _settle(tester);
  });

  /// How strongly [finder]'s paint comes through the fades above it.
  double shownAlpha(WidgetTester tester, Finder finder) {
    var alpha = 1.0;
    for (RenderObject? o = tester.renderObject(finder); o != null; o = o.parent) {
      if (o is RenderAnimatedOpacity) alpha *= o.opacity.value;
      if (o is RenderOpacity) alpha *= o.opacity;
    }
    return alpha;
  }

  testWidgets('the star and options are gone before the title has moved away from them',
      (tester) async {
    await mountFlightScene(tester);
    await _open(tester);
    final buttons = [find.byIcon(Icons.star_border_rounded), find.byIcon(Icons.more_horiz_rounded)];
    for (final button in buttons) {
      expect(shownAlpha(tester, button), 1);
    }
    final finger = await _Finger.down(tester, const Offset(200, 120));
    await finger.move(20);
    var seenFaint = false;
    for (var i = 0; i < 40; i++) {
      await finger.move(12);
      final c = _frame(tester)!.c;
      for (final button in buttons) {
        final alpha = shownAlpha(tester, button);
        if (c >= 0.3) expect(alpha, 0, reason: 'c=$c');
        if (alpha > 0 && alpha < 1) seenFaint = true;
      }
    }
    expect(seenFaint, isTrue, reason: 'faded, not cut');
    // Up again by the same way: they are back.
    for (var i = 0; i < 45; i++) {
      await finger.move(-12);
    }
    await finger.up();
    await _settle(tester);
    for (final button in buttons) {
      expect(shownAlpha(tester, button), 1);
    }
  });
}
