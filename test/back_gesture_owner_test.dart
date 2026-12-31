import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/back_gesture.dart';
import 'package:music_streaming_app/m3/components/m3_sheet.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';

final _root = GlobalKey<NavigatorState>();
final _shell = GlobalKey<NavigatorState>();
bool _player = false;

Future<void> _gesture(WidgetTester tester, String method,
    [double progress = 0]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(MethodCall(
      method,
      method == 'commitBackGesture'
          ? null
          : {
              'touchOffset': [5.0, 300.0],
              'progress': progress,
              'swipeEdge': 0,
            },
    )),
    (_) {},
  );
  await tester.pump();
}

Future<void> _swipe(WidgetTester tester) async {
  await _gesture(tester, 'startBackGesture');
  await _gesture(tester, 'updateBackGestureProgress', .5);
  await _gesture(tester, 'commitBackGesture');
  await tester.pumpAndSettle();
}

/// The app's shape: a shell with its own navigator inside the root's, and a
/// page open in it.
Future<void> _pump(WidgetTester tester, ThemeData theme) async {
  _player = false;
  await tester.pumpWidget(MaterialApp(
    navigatorKey: _root,
    theme: theme.copyWith(platform: TargetPlatform.android),
    builder: (context, child) =>
        BackGestureScope(covered: () => _player, child: child!),
    home: Navigator(
      key: _shell,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('tabs'))),
    ),
  ));
  _shell.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('page'))));
  await tester.pumpAndSettle();
}

void main() {
  final themes = {
    'glass': GlassTheme.build(AccentColors.peach),
    'Material You': M3Theme.build(
        scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
        black: false),
  };
  for (final MapEntry(key: name, value: theme) in themes.entries) {
    testWidgets('$name: a swipe takes the page back', (tester) async {
      await _pump(tester, theme);
      await _swipe(tester);
      expect(find.text('page'), findsNothing);
    });

    testWidgets('$name: a sheet over the shell goes, the page stays',
        (tester) async {
      await _pump(tester, theme);
      showM3Sheet<void>(
          context: _root.currentContext!,
          builder: (_, __) =>
              const SizedBox(height: 200, child: Text('sheet')));
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);
      await _swipe(tester);
      expect(find.text('sheet'), findsNothing);
      expect(find.text('page'), findsOneWidget);
      await _swipe(tester);
      expect(find.text('page'), findsNothing);
    });

    testWidgets('$name: under the open player the page stays', (tester) async {
      await _pump(tester, theme);
      _player = true;
      final route = ModalRoute.of(tester.element(find.text('page')))!;
      expect(ownsBackGesture(route), isFalse);
      await _gesture(tester, 'startBackGesture');
      await _gesture(tester, 'updateBackGestureProgress', .5);
      expect(route.animation!.value, 1);
      // It can be popped again right after.
      expect(route.popDisposition, RoutePopDisposition.pop);
      _player = false;
      expect(ownsBackGesture(route), isTrue);
    });
  }
}
