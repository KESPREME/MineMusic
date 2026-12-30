import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_buttons.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';

import 'b1_harness.dart';

RRect _container(WidgetTester tester, Finder finder, [int i = 0]) =>
    rrects(tester, finder)[i];

void main() {
  catchHaptics();

  group('M3Button', () {
    final button = find.byType(M3Button);

    testWidgets('five heights, each at least a 48 dp target', (tester) async {
      final heights = <double>[];
      for (final size in M3ButtonSize.values) {
        await tester.pumpWidget(
          app(M3Button(label: 'Play', size: size, onPressed: () {})),
        );
        await tester.pumpAndSettle();
        heights.add(_container(tester, button).height);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      }
      expect(heights, [32, 40, 56, 96, 136]);
    });

    testWidgets('a pill that tightens its corners under a finger', (
      tester,
    ) async {
      await tester.pumpWidget(app(M3Button(label: 'Play', onPressed: () {})));
      expect(_container(tester, button).tlRadiusX, 20);
      final gesture = await tester.startGesture(tester.getCenter(button));
      await frames(tester);
      expect(_container(tester, button).tlRadiusX, 8);
      await gesture.up();
      await frames(tester);
      expect(_container(tester, button).tlRadiusX, 20);
    });

    testWidgets('the four looks take their colours from the scheme', (
      tester,
    ) async {
      Future<List<Paint>> paints(M3ButtonVariant variant) async {
        await tester.pumpWidget(
          app(M3Button(label: 'Play', variant: variant, onPressed: () {})),
        );
        return rrectPaints(tester, button);
      }

      expect(
        (await paints(M3ButtonVariant.filled)).single.color,
        isSameColorAs(scheme.primary),
      );
      expect(
        (await paints(M3ButtonVariant.tonal)).single.color,
        isSameColorAs(scheme.secondaryContainer),
      );
      final outlined = await paints(M3ButtonVariant.outlined);
      expect(outlined.single.style, PaintingStyle.stroke);
      expect(outlined.single.color, isSameColorAs(scheme.outlineVariant));
      expect(await paints(M3ButtonVariant.text), isEmpty);
    });

    testWidgets('a long label at large text wraps inside 360 dp', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          M3Button(
            label: 'Download every song in this very long playlist for later',
            icon: Icons.download,
            onPressed: () {},
          ),
          textScale: 1.3,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(button).width, lessThanOrEqualTo(360));
      expect(_container(tester, button).height, greaterThan(40));
    });

    testWidgets('disabled is dimmed and silent', (tester) async {
      await tester.pumpWidget(
        app(const M3Button(label: 'Play', onPressed: null)),
      );
      expect(rrectPaints(tester, button).single.color.a, closeTo(0.12, 0.005));
    });
  });

  group('M3IconButton', () {
    final button = find.byType(M3IconButton);

    Widget toggle(bool selected, {M3ButtonShape shape = M3ButtonShape.round}) =>
        M3IconButton(
          icon: Icons.favorite_border,
          selectedIcon: Icons.favorite,
          semanticLabel: 'Like',
          selected: selected,
          shape: shape,
          variant: M3IconButtonVariant.filled,
          onPressed: () {},
        );

    testWidgets('three widths', (tester) async {
      final widths = <double>[];
      for (final width in M3IconWidth.values) {
        await tester.pumpWidget(
          app(
            M3IconButton(
              icon: Icons.add,
              semanticLabel: 'Add',
              size: M3ButtonSize.medium,
              width: width,
              variant: M3IconButtonVariant.tonal,
              onPressed: () {},
            ),
          ),
        );
        widths.add(_container(tester, button).width);
      }
      expect(widths, [48, 56, 72]);
    });

    testWidgets('a narrow one still has a 48 dp target', (tester) async {
      await tester.pumpWidget(
        app(
          M3IconButton(
            icon: Icons.add,
            semanticLabel: 'Add',
            width: M3IconWidth.narrow,
            onPressed: () {},
          ),
        ),
      );
      expect(tester.getSize(button), const Size(48, 48));
    });

    testWidgets('switching turns round into square, and back', (tester) async {
      await tester.pumpWidget(app(toggle(false)));
      expect(_container(tester, button).tlRadiusX, 20);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      await tester.pumpWidget(app(toggle(true)));
      await frames(tester);
      expect(_container(tester, button).tlRadiusX, 12);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(
        rrectPaints(tester, button).single.color,
        isSameColorAs(scheme.primary),
      );

      await tester.pumpWidget(app(toggle(false, shape: M3ButtonShape.square)));
      await frames(tester);
      expect(_container(tester, button).tlRadiusX, 12);
      await tester.pumpWidget(app(toggle(true, shape: M3ButtonShape.square)));
      await frames(tester);
      expect(_container(tester, button).tlRadiusX, 20);
    });

    testWidgets('reads as a named toggle', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(app(toggle(true)));
      expect(
        tester.getSemantics(button),
        isSemantics(
          label: 'Like',
          isButton: true,
          isToggled: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('reduced motion switches shape at once', (tester) async {
      await tester.pumpWidget(app(toggle(false), reduced: true));
      await tester.pumpWidget(app(toggle(true), reduced: true));
      await tester.pump();
      expect(_container(tester, button).tlRadiusX, 12);
    });
  });

  group('M3SplitButton', () {
    final split = find.byType(M3SplitButton);

    Widget build(List<String> log, {bool open = false}) => M3SplitButton(
          label: 'Play',
          icon: Icons.play_arrow,
          menuOpen: open,
          onPressed: () => log.add('play'),
          onMenu: () => log.add('menu'),
        );

    testWidgets('two buttons 2 dp apart, small corners between', (
      tester,
    ) async {
      await tester.pumpWidget(app(build([])));
      final left = _container(tester, split);
      final right = _container(tester, split, 1);
      final halves = find.descendant(of: split, matching: find.byType(M3Press));
      final a = tester.getRect(halves.first);
      final b = tester.getRect(halves.last);
      expect(b.left - a.right, closeTo(2, 1e-3));
      expect(b.height, a.height);
      expect(right.width, 48);
      expect(left.tlRadiusX, 20);
      expect(left.trRadiusX, 4);
      expect(right.tlRadiusX, 4);
      expect(right.trRadiusX, 20);
    });

    testWidgets('each half calls its own', (tester) async {
      final log = <String>[];
      await tester.pumpWidget(app(build(log)));
      await tester.tap(find.text('Play'));
      await frames(tester);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await frames(tester);
      expect(log, ['play', 'menu']);
    });

    testWidgets('an open menu rounds the second half and turns the arrow', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(app(build([])));
      double turn() => tester
          .widget<Transform>(
            find
                .ancestor(
                  of: find.byIcon(Icons.keyboard_arrow_down),
                  matching: find.byType(Transform),
                )
                .first,
          )
          .transform
          .storage[0];
      expect(turn(), 1);
      await tester.pumpWidget(app(build([], open: true)));
      await frames(tester);
      expect(turn(), closeTo(-1, 1e-6));
      final right = _container(tester, split, 1);
      expect(right.tlRadiusX, 20);
      expect(right.trRadiusX, 20);
      expect(
        tester.getSemantics(find.bySemanticsLabel('More options')),
        isSemantics(isButton: true, isToggled: true),
      );
      semantics.dispose();
    });

    testWidgets('pressing and opening paint, they never lay out', (
      tester,
    ) async {
      await tester.pumpWidget(app(build([])));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Play')),
      );
      await tester.pumpWidget(app(build([], open: true)));
      await tester.pump();
      final count = await layoutsDuring(() async {
        await frames(tester, 30);
        await gesture.up();
        await frames(tester, 30);
      });
      expect(count, 0);
    });

    testWidgets('right to left puts the action on the right', (tester) async {
      await tester.pumpWidget(app(build([]), rtl: true));
      final play = _container(tester, split);
      expect(play.trRadiusX, 20);
      expect(play.tlRadiusX, 4);
      expect(
        tester.getCenter(find.text('Play')).dx,
        greaterThan(
          tester.getCenter(find.byIcon(Icons.keyboard_arrow_down)).dx,
        ),
      );
    });

    testWidgets('fits long text at 360 dp', (tester) async {
      await tester.pumpWidget(
        app(
          M3SplitButton(
            label: 'Shuffle every downloaded song in the library tonight',
            menuOpen: false,
            onPressed: () {},
            onMenu: () {},
          ),
          textScale: 1.3,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(split).width, lessThanOrEqualTo(360));
    });
  });
}
