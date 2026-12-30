import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_dialog.dart';

import 'host.dart';

late Future<String?> _result;

Widget _opener({bool dismissible = true, int lines = 1}) => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => _result = showM3Dialog<String>(
            context: context,
            barrierDismissible: dismissible,
            builder: (context) => M3Dialog(
              icon: Icons.delete_outline_rounded,
              title: 'Remove download?',
              content: Text('The song stays in your library. ' * lines),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Keep')),
                FilledButton(
                    onPressed: () => Navigator.of(context).pop('removed'),
                    child: const Text('Remove')),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );

Finder get _card => find.byKey(M3Dialog.surfaceKey);

void main() {
  testWidgets('shows its parts and returns the action', (tester) async {
    await pumpHost(tester, _opener());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    expect(find.text('Remove download?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(await _result, 'removed');
    expect(_card, findsNothing);
  });

  testWidgets('a tap outside closes it, unless it may not', (tester) async {
    await pumpHost(tester, _opener());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_card, findsNothing);

    await pumpHost(tester, _opener(dismissible: false));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_card, findsOneWidget);
  });

  testWidgets('grows in on a spring, by transform', (tester) async {
    await pumpHost(tester, _opener());
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final layout = tester.getSize(_card);
    final widths = <double>[];
    for (var i = 0; i < 60; i++) {
      widths.add(tester.getRect(_card).width);
      expect(tester.getSize(_card), layout);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    final rest = tester.getRect(_card).width;
    expect(rest, layout.width);
    expect(widths.first, lessThan(rest * 0.95));
    expect(widths.reduce((a, b) => a > b ? a : b), greaterThan(rest));
  });

  testWidgets('reduced motion shows it at full size', (tester) async {
    await pumpHost(tester, _opener(), reduced: true);
    await tester.tap(find.text('open'));
    await tester.pump();
    expect(tester.getRect(_card).width, tester.getSize(_card).width);
    await tester.pumpAndSettle();
  });

  testWidgets('long content scrolls under the actions at text x1.3',
      (tester) async {
    await pumpHost(tester, _opener(lines: 60),
        size: const Size(360, 480), textScale: 1.3);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final card = tester.getRect(_card);
    expect(card.top, greaterThanOrEqualTo(24));
    expect(card.bottom, lessThanOrEqualTo(480 - 24));
    expect(tester.getRect(find.text('Remove')).bottom, lessThan(card.bottom));
    expect(tester.getSize(find.byType(FilledButton)).height,
        greaterThanOrEqualTo(48));
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -100));
  });

  testWidgets('is announced by its title', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _opener());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('Remove download?')),
        isSemantics(label: 'Remove download?', namesRoute: true));
    handle.dispose();
  });
}
