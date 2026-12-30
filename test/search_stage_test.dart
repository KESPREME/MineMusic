import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/search_stage.dart';

/// The shell in small: a navigator, and search in an overlay above it until it
/// settles.
class _Shell {
  final nav = GlobalKey<NavigatorState>();
  final screen = GlobalKey();
  final stage = SearchStage();
  final field = FocusNode();
  int removed = 0;

  Widget get _search => _Search(key: screen);

  Widget build() => MaterialApp(
        home: Stack(
          children: [
            Navigator(
              key: nav,
              observers: [stage],
              onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Home'))),
            ),
            ValueListenableBuilder(
              valueListenable: stage.settled,
              builder: (context, settled, _) => settled ? const SizedBox.shrink() : _search,
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(height: 60, child: Material(child: TextField(focusNode: field))),
            ),
          ],
        ),
      );

  void settle() => stage.settle(
        nav.currentState!,
        (_) => ValueListenableBuilder(
          valueListenable: stage.settled,
          builder: (context, settled, _) => settled ? _search : const SizedBox.shrink(),
        ),
        onRemoved: () => removed++,
      );

  Route<void> open(String name) {
    final route = MaterialPageRoute<void>(builder: (_) => Scaffold(body: Text(name)));
    nav.currentState!.push(route);
    return route;
  }
}

class _Search extends StatefulWidget {
  const _Search({super.key});
  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  static int made = 0;
  @override
  void initState() {
    super.initState();
    made++;
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Search')));
}

void main() {
  late _Shell shell;
  setUp(() {
    shell = _Shell();
    _SearchState.made = 0;
  });

  testWidgets('a page opened by anyone slides in over search, not over Home', (tester) async {
    await tester.pumpWidget(shell.build());
    shell.settle();
    await tester.pump();
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Home'), findsNothing, reason: 'opaque from its first frame');

    shell.open('Album');
    expect(shell.stage.covered.value, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Search').hitTestable(), findsNothing);
    expect(find.text('Search'), findsOneWidget, reason: 'still what the page covers');
    expect(find.text('Home'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Album').hitTestable(), findsOneWidget);

    shell.nav.currentState!.pop();
    expect(shell.stage.covered.value, isFalse, reason: 'the bar changes as the page starts to leave');
    await tester.pumpAndSettle();
    expect(find.text('Search').hitTestable(), findsOneWidget);
    expect(_SearchState.made, 1, reason: 'one search throughout');
  });

  testWidgets('the field keeps the focus, and so the keyboard', (tester) async {
    await tester.pumpWidget(shell.build());
    shell.field.requestFocus();
    await tester.pump();
    var lost = 0;
    shell.field.addListener(() => lost += shell.field.hasFocus ? 0 : 1);
    shell.settle();
    await tester.pumpAndSettle();
    expect(shell.field.hasPrimaryFocus, isTrue);
    expect(lost, 0, reason: 'not even for a moment');
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('lifted from under a page, it draws over it and the page stays', (tester) async {
    await tester.pumpWidget(shell.build());
    shell.settle();
    await tester.pump();
    shell.open('Album');
    await tester.pumpAndSettle();

    shell.stage.lift();
    await tester.pump();
    expect(find.text('Search').hitTestable(), findsOneWidget);
    expect(_SearchState.made, 1);
    expect(shell.removed, 0);

    // Settling again puts it above that page.
    shell.settle();
    await tester.pump();
    expect(shell.stage.isOnTop, isTrue);
    shell.stage.lift();
    await tester.pump();
    shell.nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(shell.nav.currentState!.canPop(), isFalse);
  });

  testWidgets('a sheet is on it but does not cover it', (tester) async {
    await tester.pumpWidget(shell.build());
    shell.settle();
    await tester.pump();
    showModalBottomSheet<void>(context: shell.screen.currentContext!, builder: (_) => const Text('Sheet'));
    await tester.pumpAndSettle();
    expect(shell.stage.covered.value, isFalse);
    expect(shell.stage.isOnTop, isFalse, reason: 'back closes the sheet first');
  });

  testWidgets('its owner hears when the page is popped by something else', (tester) async {
    await tester.pumpWidget(shell.build());
    shell.settle();
    await tester.pump();
    shell.open('Album');
    await tester.pumpAndSettle();
    shell.nav.currentState!.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    expect(shell.removed, 1);
    expect(shell.stage.settled.value, isFalse);
    expect(shell.stage.covered.value, isFalse);
  });
}
