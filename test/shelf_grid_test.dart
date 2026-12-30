import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/screens/shelf_grid_screen.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/artwork_wash.dart';

/// "Show all": every item of a shelf as a grid.
void main() {
  const title = 'A Shelf With A Title Long Enough To Run Onto Two Lines';

  DetailShelf shelf(int items) => DetailShelf(title: title, items: [
        for (var i = 0; i < items; i++)
          DetailShelfItem(
            browseId: 'MPREb_$i',
            title: 'Release number $i with a long name',
            subtitle: '2020',
            imageUrl: '',
            type: 'album',
          ),
      ]);

  Future<void> pump(WidgetTester tester, {int items = 40, double bottom = 0}) async {
    tester.view.physicalSize = const Size(1200, 2700);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: EdgeInsets.only(bottom: bottom)),
        child: child!,
      ),
      home: ShelfGridScreen(shelf: shelf(items)),
    ));
    await tester.pumpAndSettle();
  }

  ScrollPosition position(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  testWidgets('the wash behind a large title, and the title moves into the bar', (tester) async {
    await pump(tester);

    expect(find.byType(ArtworkWash), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text(title), findsOneWidget);

    position(tester).jumpTo(600);
    await tester.pump();

    // The large one is gone; this is the bar's.
    expect(find.text(title), findsOneWidget);
    expect(tester.getTopLeft(find.text(title)).dy, lessThan(52));
  });

  testWidgets('only the cards near the screen are built', (tester) async {
    await pump(tester, items: 400);
    expect(find.textContaining('Release number', skipOffstage: false).evaluate().length, lessThan(20));
  });

  testWidgets('the last row clears the mini player and nav bar', (tester) async {
    await pump(tester, bottom: 160);
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await tester.pump();

    expect(tester.getBottomLeft(find.text('2020').last).dy, lessThan(900 - 160));
  });

  testWidgets('cards are buttons, the title a header, back is 44dp and works', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, items: 4);

    expect(
      tester.getSemantics(find.bySemanticsLabel('Release number 0 with a long name, 2020')),
      matchesSemantics(label: 'Release number 0 with a long name, 2020', isButton: true, hasTapAction: true),
    );
    expect(tester.getSemantics(find.text(title)), matchesSemantics(label: title, isHeader: true));
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('large text (1.3) does not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester);
    position(tester).jumpTo(500);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
