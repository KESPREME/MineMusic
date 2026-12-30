import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';
import 'package:music_streaming_app/m3/components/m3_switch.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'm3_host.dart';

final _thumb = find.byKey(const ValueKey('thumb'));

/// The thumb's centre, from the middle of the switch.
double _at(WidgetTester tester) =>
    tester.getCenter(_thumb).dx - tester.getCenter(find.byType(M3Switch)).dx;

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  Widget toggle(List<bool> log, {bool start = false, bool enabled = true}) {
    var value = start;
    return StatefulBuilder(
      builder: (context, setState) => Center(
        child: M3Switch(
          value: value,
          semanticLabel: 'Shuffle',
          onChanged: enabled
              ? (v) => setState(() {
                    log.add(v);
                    value = v;
                  })
              : null,
        ),
      ),
    );
  }

  testWidgets('a tap springs the thumb over, past the end and back',
      (tester) async {
    final log = <bool>[];
    await tester.pumpWidget(host(toggle(log)));
    expect(_at(tester), -10);
    await tester.tap(find.byType(M3Switch));
    var furthest = -10.0;
    for (var i = 0; i < 150; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      if (_at(tester) > furthest) furthest = _at(tester);
    }
    expect(log, [true]);
    expect(furthest, greaterThan(10));
    expect(_at(tester), closeTo(10, .01));
    expect(felt, [M3Haptic.toggleOn]);
  });

  testWidgets('reduced motion moves at once', (tester) async {
    await tester.pumpWidget(host(toggle([]), reduced: true));
    await tester.tap(find.byType(M3Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 8));
    expect(_at(tester), closeTo(10, .01));
    await frames(tester);
  });

  testWidgets('dragging switches, mirrored in RTL', (tester) async {
    final log = <bool>[];
    await tester.pumpWidget(host(toggle(log), rtl: true));
    expect(_at(tester), 10);
    await tester.drag(find.byType(M3Switch), const Offset(-60, 0));
    await frames(tester);
    expect(log, [true]);
    expect(_at(tester), closeTo(-10, .01));
    expect(felt, [M3Haptic.toggleOn]);
  });

  testWidgets('disabled neither taps nor drags', (tester) async {
    final log = <bool>[];
    await tester.pumpWidget(host(toggle(log, enabled: false)));
    await tester.tap(find.byType(M3Switch));
    await tester.drag(find.byType(M3Switch), const Offset(60, 0));
    await frames(tester);
    expect(log, isEmpty);
    expect(_at(tester), -10);
  });

  testWidgets('is a named toggle of at least 48 dp, in pure black too',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(toggle([], start: true), black: true));
    expect(tester.getSemantics(find.byType(M3Press)),
        isSemantics(label: 'Shuffle', isToggled: true, isEnabled: true));
    final size = tester.getSize(find.byType(M3Press));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
    handle.dispose();
  });
}
