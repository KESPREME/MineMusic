import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_chip.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'm3_host.dart';

double _corner(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(find
      .descendant(of: find.byType(M3Chip), matching: find.byType(DecoratedBox))
      .first);
  final radius = (box.decoration as BoxDecoration).borderRadius!;
  return (radius as BorderRadius).topLeft.x;
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  Widget chip({bool enabled = true}) {
    var selected = false;
    return StatefulBuilder(
      builder: (context, setState) => Center(
        child: M3Chip(
          label: 'Chill',
          selected: selected,
          onSelected: enabled ? (v) => setState(() => selected = v) : null,
        ),
      ),
    );
  }

  testWidgets('selecting morphs the corners, ticks and feels on',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(chip()));
    expect(_corner(tester), 8);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    await tester.tap(find.text('Chill'));
    await frames(tester);
    expect(_corner(tester), closeTo(20, .1));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(felt, [M3Haptic.toggleOn]);
    expect(tester.getSemantics(find.byType(M3Press)),
        isSemantics(label: 'Chill', isButton: true, isSelected: true));
    expect(
        tester.getSize(find.byType(M3Press)).height, greaterThanOrEqualTo(48));
    handle.dispose();
  });

  testWidgets('disabled ignores a tap', (tester) async {
    await tester.pumpWidget(host(chip(enabled: false)));
    await tester.tap(find.text('Chill'));
    await frames(tester);
    expect(_corner(tester), 8);
    expect(felt, isEmpty);
  });

  testWidgets('long labels fit a narrow wrap and an endless row',
      (tester) async {
    final chip = M3Chip(
        label: 'a very long mood name ' * 5,
        selected: true,
        onSelected: (_) {});
    await tester.pumpWidget(
        host(Wrap(children: [chip]), scale: 1.3, width: 360, rtl: true));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(host(SizedBox(
        height: 60,
        child: ListView(scrollDirection: Axis.horizontal, children: [chip]))));
    expect(tester.takeException(), isNull);
  });
}
