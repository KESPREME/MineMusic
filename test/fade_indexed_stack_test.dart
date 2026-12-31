import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/fade_indexed_stack.dart';

/// TABS SWITCH INSTANTLY.
///
/// Switching tabs is the most frequent action in the app, and any duration reads
/// as delay at that frequency. The stack used to fade out for 150 ms, leave one
/// empty frame, then fade in for 150 ms, as an opacity layer over every tab,
/// glass included. The tab bar's own indicator already says where you are.
/// The stack still keeps every tab alive, so state and scroll positions survive.

class _Counter extends StatefulWidget {
  const _Counter(this.name);

  final String name;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => setState(() => taps++),
        child: Center(child: Text('${widget.name}:$taps')),
      );
}

void main() {
  late ValueNotifier<int> index;

  setUp(() => index = ValueNotifier<int>(0));
  tearDown(() => index.dispose());

  Future<void> pumpStack(WidgetTester tester) => tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: index,
            builder: (context, i, _) => FadeIndexedStack(
              index: i,
              children: const [_Counter('a'), _Counter('b'), _Counter('c')],
            ),
          ),
        ),
      );

  testWidgets('the new tab is shown in the very next frame, with nothing mid-way',
      (tester) async {
    await pumpStack(tester);
    expect(find.text('a:0'), findsOneWidget);
    expect(find.text('b:0'), findsNothing, reason: 'offstage tabs are not shown');

    index.value = 1;
    await tester.pump();

    expect(find.text('b:0'), findsOneWidget);
    expect(find.text('a:0'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('there is no fade over the tabs, before, during or after a switch',
      (tester) async {
    final fades = find.descendant(
      of: find.byType(FadeIndexedStack),
      matching: find.byWidgetPredicate(
        (w) => w is FadeTransition || w is Opacity || w is AnimatedOpacity,
      ),
    );
    await pumpStack(tester);
    expect(fades, findsNothing);

    index.value = 2;
    await tester.pump();
    expect(fades, findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    expect(fades, findsNothing);
  });

  testWidgets('every tab keeps its state while it is away', (tester) async {
    await pumpStack(tester);
    await tester.tap(find.text('a:0'));
    await tester.pump();
    await tester.tap(find.text('a:1'));
    await tester.pump();
    expect(find.text('a:2'), findsOneWidget);

    index.value = 1;
    await tester.pump();
    await tester.tap(find.text('b:0'));
    await tester.pump();

    index.value = 0;
    await tester.pump();
    expect(find.text('a:2'), findsOneWidget, reason: 'tab a was kept alive');
    index.value = 1;
    await tester.pump();
    expect(find.text('b:1'), findsOneWidget, reason: 'and so was tab b');
  });

  testWidgets('a scroll position survives a round trip', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<int>(
          valueListenable: index,
          builder: (context, i, _) => FadeIndexedStack(
            index: i,
            children: [
              ListView.builder(
                controller: controller,
                itemCount: 100,
                itemBuilder: (_, n) => SizedBox(height: 50, child: Text('row $n')),
              ),
              const SizedBox(),
            ],
          ),
        ),
      ),
    );
    controller.jumpTo(600);
    await tester.pump();

    index.value = 1;
    await tester.pump();
    index.value = 0;
    await tester.pump();

    expect(controller.offset, 600);
  });
}
