import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/back_gesture.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/m3/tokens/m3_corners.dart';
import 'package:music_streaming_app/m3/tokens/m3_type.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';

final red = schemeFromSeed(const Color(0xFFD32F2F), Brightness.dark);
final teal = schemeFromSeed(const Color(0xFF00897B), Brightness.dark);
final blue = schemeFromSeed(const Color(0xFF1565C0), Brightness.dark);

double radiusOf(ShapeBorder? shape) =>
    ((shape! as RoundedRectangleBorder).borderRadius as BorderRadius).topLeft.x;

/// Counts layouts below a theme: a colour change must not cause one.
class CountLayouts extends SingleChildRenderObjectWidget {
  const CountLayouts(this.count, {super.key, super.child});

  final List<int> count;

  @override
  RenderObject createRenderObject(BuildContext context) => _Counter(count);
}

class _Counter extends RenderProxyBox {
  _Counter(this.count);

  final List<int> count;

  @override
  void performLayout() {
    count[0]++;
    super.performLayout();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M3Theme.build', () {
    test('component shapes come from the corner scale', () {
      final t = M3Theme.build(scheme: red, black: false);
      expect(t.colorScheme, red);
      expect(t.scaffoldBackgroundColor, red.surface);
      expect(radiusOf(t.cardTheme.shape), M3Corners.medium);
      expect(radiusOf(t.chipTheme.shape), M3Corners.small);
      expect(radiusOf(t.bottomSheetTheme.shape), M3Corners.extraLarge);
      expect(radiusOf(t.dialogTheme.shape), M3Corners.extraLarge);
      expect(radiusOf(t.snackBarTheme.shape), M3Corners.large);
      expect(t.snackBarTheme.behavior, SnackBarBehavior.floating);
      expect(
          (t.inputDecorationTheme.border! as UnderlineInputBorder)
              .borderRadius
              .topLeft
              .x,
          M3Corners.large);
      expect(t.navigationBarTheme.indicatorShape, isA<StadiumBorder>());
      final button = t.iconButtonTheme.style!.shape!;
      expect(button.resolve({}), isA<StadiumBorder>());
      expect(radiusOf(button.resolve({WidgetState.pressed})), M3Corners.medium);
      expect(t.switchTheme.thumbIcon!.resolve({WidgetState.selected}),
          isNotNull);
      expect(t.switchTheme.thumbIcon!.resolve({}), isNull);
    });

    test('predictive back on Android', () {
      final t = M3Theme.build(scheme: red, black: false);
      expect(t.pageTransitionsTheme.builders[TargetPlatform.android],
          isA<OwnedBackTransitionsBuilder>().having((b) => b.inner,
              'inner', isA<PredictiveBackPageTransitionsBuilder>()));
    });

    test('type comes from M3Type', () {
      final t = M3Theme.build(scheme: red, black: false);
      expect(t.textTheme.bodyLarge!.fontFamily, 'Google Sans Flex');
      expect(t.textTheme.bodyLarge!.color, red.onSurface);
      expect(t.extension<M3Emphasized>()!.styles.bodyLarge!.fontWeight,
          FontWeight.w500);
    });

    test('black', () {
      final t = M3Theme.build(scheme: red, black: true);
      expect(t.colorScheme.surface, const Color(0xFF000000));
      expect(t.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(t.colorScheme.surfaceContainer, red.surfaceContainer);
    });

    testWidgets('switching from glass and back does not throw', (tester) async {
      Widget app(ThemeData theme) => MaterialApp(
            theme: theme,
            home: const Scaffold(
                body: Column(children: [Text('a'), Chip(label: Text('b'))])),
          );
      // As main.dart builds the glass text theme: from the root theme.
      late TextTheme rooted;
      await tester.pumpWidget(Builder(builder: (context) {
        rooted = Theme.of(context).textTheme;
        return const SizedBox();
      }));
      final glass = GlassTheme.build(AccentColors.peach, textTheme: rooted);
      await tester.pumpWidget(app(glass));
      await tester.pumpWidget(app(M3Theme.build(scheme: red, black: false)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(glass));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });

  group('M3AlbumTheme', () {
    late ColorScheme seen;
    late int plainBuilds;
    late int themedBuilds;
    late List<int> layouts;
    late Widget child;

    setUp(() {
      plainBuilds = 0;
      themedBuilds = 0;
      layouts = [0];
      child = Column(children: [
        Builder(builder: (context) {
          plainBuilds++;
          return const SizedBox(width: 10, height: 10);
        }),
        CountLayouts(
          layouts,
          child: Builder(builder: (context) {
            themedBuilds++;
            seen = Theme.of(context).colorScheme;
            return Row(mainAxisSize: MainAxisSize.min, children: [
              ColoredBox(
                  color: seen.primary,
                  child: const SizedBox(width: 10, height: 10)),
              Text('song', style: Theme.of(context).textTheme.bodyLarge),
              const Icon(Icons.play_arrow),
              const Text('bare'),
            ]);
          }),
        ),
      ]);
    });

    Widget app(ColorScheme scheme, {bool black = false, bool reduce = false}) =>
        MaterialApp(
          theme: M3Theme.build(scheme: blue, black: black),
          themeAnimationDuration: Duration.zero,
          builder: (context, inner) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
            child: inner!,
          ),
          home: Material(child: M3AlbumTheme(scheme: scheme, child: child)),
        );

    testWidgets('starts on its scheme without moving', (tester) async {
      await tester.pumpWidget(app(red));
      expect(seen, red);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('crossfades to a new scheme and lands exactly', (tester) async {
      await tester.pumpWidget(app(red));
      await tester.pumpWidget(app(teal));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(seen.primary, isNot(red.primary));
      expect(seen.primary, isNot(teal.primary));
      final text = tester.widget<Text>(find.text('song')).style!;
      expect(text.color, seen.onSurface);
      expect(IconTheme.of(tester.element(find.byIcon(Icons.play_arrow))).color,
          seen.onSurface);
      expect(
          DefaultTextStyle.of(tester.element(find.text('bare'))).style.color,
          seen.onSurface);
      await tester.pumpAndSettle();
      expect(seen, teal);
    });

    testWidgets('only paints: no relayout, no rebuild of what ignores it',
        (tester) async {
      await tester.pumpWidget(app(red));
      final laid = layouts[0], plain = plainBuilds, themed = themedBuilds;
      await tester.pumpWidget(app(teal));
      await tester.pumpAndSettle();
      expect(themedBuilds, greaterThan(themed + 2), reason: 'it did animate');
      expect(plainBuilds, plain);
      expect(layouts[0], laid);
    });

    testWidgets('a change mid-flight continues from what is on screen',
        (tester) async {
      await tester.pumpWidget(app(red));
      await tester.pumpWidget(app(teal));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final midway = seen.primary;
      await tester.pumpWidget(app(blue));
      expect(seen.primary, midway);
      await tester.pumpAndSettle();
      expect(seen, blue);
    });

    testWidgets('keeps the app pure black', (tester) async {
      await tester.pumpWidget(app(red, black: true));
      expect(seen.surface, const Color(0xFF000000));
      expect(seen.primary, red.primary);
    });

    testWidgets('gone mid-flight leaves no ticker behind', (tester) async {
      await tester.pumpWidget(app(red));
      await tester.pumpWidget(app(teal));
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
      expect(tester.binding.transientCallbackCount, 0);
    });
  });
}
