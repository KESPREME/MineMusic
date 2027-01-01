import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/back_gesture.dart';
import 'package:music_streaming_app/core/navigation/glass_page_transition.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_setting_mapping.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/presentation/welcome/welcome_gate.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/deep_link_service.dart';
import 'package:music_streaming_app/services/welcome/welcome_store.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/settings/items/about_items.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/plain_welcome.dart';

/// Records what is stored; a write can be held back.
class _Store extends WelcomeStore {
  final saved = <WelcomeState>[];
  Completer<void>? gate;

  @override
  Future<void> save(WelcomeState state) async {
    await gate?.future;
    saved.add(state);
  }
}

int _appsMade = 0;

class _App extends StatefulWidget {
  const _App();

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  @override
  void initState() {
    super.initState();
    _appsMade++;
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: Text('the app')),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Store store;
  late GlobalKey<NavigatorState> navigator;
  late int built;
  late bool covered;
  late int left;

  setUp(() {
    store = _Store();
    navigator = GlobalKey<NavigatorState>();
    built = 0;
    covered = false;
    left = 0;
    _appsMade = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppPlatform.channel, (call) async {
      if (call.method == 'moveToBack') left++;
      return true;
    });
  });

  WelcomeController make({bool due = true, int page = 0}) {
    final c = WelcomeController(store: store, due: due, page: page);
    addTearDown(c.dispose);
    return c;
  }

  // The contract as the pages get it.
  late Future<void> Function({required bool skipped}) onDone;
  late VoidCallback onReveal;

  Future<void> pump(WidgetTester tester, WelcomeController? controller,
      {WelcomePageBuilder? welcome, ThemeData? theme}) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: theme ?? GlassTheme.build(AccentColors.peach),
      builder: (context, child) {
        Widget app(BuildContext context, bool under) {
          built++;
          covered = under;
          // As GlobalMusicOverlay has one of its own, inside the gate's.
          return BackGestureScope(covered: () => false, child: child!);
        }

        return WelcomeGate(
            controller: controller, app: app, welcome: welcome ?? plainWelcome);
      },
      home: const _App(),
    ));
  }

  Widget hooks(
    BuildContext context, {
    required int initialPage,
    required ValueChanged<int> onPage,
    required Future<void> Function({required bool skipped}) onDone_,
    required VoidCallback onRevealApp,
  }) {
    onDone = onDone_;
    onReveal = onRevealApp;
    return Center(child: Text('welcome at $initialPage'));
  }

  Widget spy(BuildContext context,
          {required int initialPage,
          required ValueChanged<int> onPage,
          required Future<void> Function({required bool skipped}) onDone,
          required VoidCallback onRevealApp}) =>
      hooks(context,
          initialPage: initialPage,
          onPage: onPage,
          onDone_: onDone,
          onRevealApp: onRevealApp);

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> gesture(WidgetTester tester) async {
    Future<void> send(String method, [Object? args]) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.backGesture.name,
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall(method, args)),
          (_) {},
        );
    await send('startBackGesture', {
      'touchOffset': [5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await send('commitBackGesture');
    await tester.pumpAndSettle();
  }

  group('a fresh install', () {
    testWidgets('builds the welcome alone, no app under it', (tester) async {
      await pump(tester, make(), welcome: spy);
      expect(find.text('welcome at 0'), findsOneWidget);
      expect(built, 0);
      expect(_appsMade, 0);
      expect(navigator.currentState, isNull);
    });

    testWidgets('reveals the app under itself, out of reach', (tester) async {
      await pump(tester, make(), welcome: spy);
      onReveal();
      await tester.pump();
      expect(find.text('the app'), findsOneWidget);
      expect(find.text('welcome at 0'), findsOneWidget);
      expect(covered, isTrue);
      expect(find.text('the app').hitTestable(), findsNothing);
      expect(find.bySemanticsLabel('the app'), findsNothing);
      expect(
          find.ancestor(
              of: find.text('the app'), matching: find.byType(Opacity)),
          findsNothing);
    });

    testWidgets('builds it too when taken up again on the last page',
        (tester) async {
      await pump(tester, make(page: 4), welcome: spy);
      expect(_appsMade, 0);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(_appsMade, 1);
    });

    testWidgets('builds the app unseen once the last page is at rest',
        (tester) async {
      final c = make();
      await pump(tester, c, welcome: spy);
      c.onPage(4);
      await tester.pump(const Duration(milliseconds: 600));
      c.onPage(3);
      await tester.pump(const Duration(seconds: 2));
      expect(_appsMade, 0, reason: 'went back');
      c.onPage(4);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(_appsMade, 1);
      expect(c.revealed, isFalse);
      expect(find.text('the app'), findsNothing, reason: 'offstage');
      await onDone(skipped: false);
      await tester.pump();
      expect(find.text('the app').hitTestable(), findsOneWidget);
      expect(_appsMade, 1, reason: 'moved out, not made again');
    });

    testWidgets('stores the answer before it goes, and keeps the app it built',
        (tester) async {
      final c = make();
      await pump(tester, c, welcome: spy);
      onReveal();
      await tester.pump();
      c.onPage(4);
      store.gate = Completer<void>();
      final done = onDone(skipped: false);
      await tester.pump();
      expect(find.text('welcome at 0'), findsOneWidget,
          reason: 'not stored yet');
      store.gate!.complete();
      await done;
      await tester.pump();
      expect(store.saved.last,
          const WelcomeState(WelcomeStatus.completed, 4));
      expect(find.textContaining('welcome'), findsNothing);
      expect(find.text('the app').hitTestable(), findsOneWidget);
      expect(covered, isFalse);
      expect(_appsMade, 1, reason: 'moved out, not made again');

      // A late page report does not undo it.
      c.onPage(2);
      await tester.pump();
      expect(store.saved.last.status, WelcomeStatus.completed);
    });

    testWidgets('skip without a reveal builds the app then', (tester) async {
      await pump(tester, make(), welcome: spy);
      await onDone(skipped: true);
      await tester.pumpAndSettle();
      expect(store.saved.single.status, WelcomeStatus.skipped);
      expect(find.text('the app').hitTestable(), findsOneWidget);
      expect(navigator.currentState, isNotNull);
    });

    testWidgets('comes back at its page, and keeps it', (tester) async {
      await pump(tester, make(page: 2));
      expect(find.text('Mine Music 3 of 5'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(store.saved.last,
          const WelcomeState(WelcomeStatus.inProgress, 3));
    });

    testWidgets('has an overlay, for sliders and tooltips', (tester) async {
      await pump(tester, make(),
          welcome: (context,
                  {required initialPage,
                  required onPage,
                  required onDone,
                  required onRevealApp}) =>
              Material(child: Slider(value: 0.5, onChanged: (_) {})));
      expect(tester.takeException(), isNull);
    });
  });

  group('back', () {
    testWidgets('is claimed from Android, and again on the way back',
        (tester) async {
      final claims = <Object?>[];
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
          claims.add(call.arguments);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final c = make();
      await pump(tester, c, welcome: spy);
      expect(claims, [true]);
      c.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(claims, [true, true]);
    });

    testWidgets('goes one page back, then leaves the app', (tester) async {
      await pump(tester, make(page: 1));
      await back(tester);
      expect(find.text('Mine Music 1 of 5'), findsOneWidget);
      expect(left, 0);
      await back(tester);
      expect(left, 1);
    });

    testWidgets('the back swipe does the same', (tester) async {
      await pump(tester, make(page: 1));
      await gesture(tester);
      expect(find.text('Mine Music 1 of 5'), findsOneWidget);
      await gesture(tester);
      expect(left, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('never reaches the app under the welcome', (tester) async {
      final c = make(due: false);
      await pump(tester, c);
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('about'))));
      await tester.pumpAndSettle();
      c.replay();
      await tester.pump();
      c.reveal();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pump();

      await gesture(tester);
      expect(find.text('Mine Music 1 of 5'), findsOneWidget);
      expect(find.text('about'), findsOneWidget);
      await back(tester);
      expect(c.replaying, isFalse, reason: 'back from the first page');
      expect(find.text('about'), findsOneWidget);
      expect(left, 0);

      // And the app has its back again.
      await gesture(tester);
      expect(find.text('about'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('the glass page under it takes no swipe', (tester) async {
      final c = make(due: false);
      await pump(tester, c);
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('about'))));
      await tester.pumpAndSettle();
      expect(
          Theme.of(tester.element(find.text('about')))
              .pageTransitionsTheme
              .builders[TargetPlatform.android],
          isA<GlassPageTransitionsBuilder>());
      c.replay();
      await tester.pump();
      await gesture(tester);
      expect(c.replaying, isFalse);
      expect(find.text('about'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('see it again', () {
    testWidgets('over the running app, which is where it was left',
        (tester) async {
      final c = make(due: false);
      await pump(tester, c);
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('about'))));
      await tester.pumpAndSettle();
      final under = tester.state(find.byType(_App, skipOffstage: false));

      c.replay();
      await tester.pump();
      expect(find.text('Mine Music 1 of 5'), findsOneWidget);
      expect(find.text('about'), findsNothing, reason: 'not painted');
      expect(find.text('about', skipOffstage: false), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      expect(find.text('about').hitTestable(), findsOneWidget);
      expect(tester.state(find.byType(_App, skipOffstage: false)), same(under));
      expect(_appsMade, 1);
      expect(store.saved, isEmpty);

      // The next showing starts at the first page again.
      c.replay();
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pump();
      c.endReplay();
      c.replay();
      await tester.pump();
      expect(find.text('Mine Music 1 of 5'), findsOneWidget);
      expect(store.saved, isEmpty);
    });

    for (final materialYou in [false, true]) {
      testWidgets(
          'from the ${materialYou ? 'Material You' : 'glass'} Settings row',
          (tester) async {
        final c = make(due: false);
        await pump(
          tester,
          c,
          theme: materialYou
              ? M3Theme.build(
                  scheme: ColorScheme.fromSeed(seedColor: Colors.teal),
                  black: false)
              : null,
        );
        navigator.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
                  body: materialYou
                      ? kM3SettingRows['about.introduction']!()
                      : const IntroductionItem(),
                )));
        await tester.pumpAndSettle();
        await tester.tap(find.text('See the introduction again'));
        await tester.pump();
        expect(c.replaying, isTrue);
      });
    }

    testWidgets('no welcome, no layers of its own', (tester) async {
      await pump(tester, null);
      expect(built, 1);
      // Nothing of the gate's is laid out or painted between it and the app.
      final gate = tester.element(find.byType(WelcomeGate));
      final between = <Widget>[];
      tester.element(find.byType(Navigator)).visitAncestorElements((e) {
        if (e == gate) return false;
        between.add(e.widget);
        return true;
      });
      // (The Semantics is the framework's own, round the navigator.)
      expect(
          between.whereType<RenderObjectWidget>().where((w) => w is! Semantics),
          isEmpty);
    });
  });

  group('launch', () {
    const fresh = WelcomeLaunch();

    test('by deep link: not shown now, still due', () async {
      SharedPreferences.setMockInitialValues({});
      final real = WelcomeStore(
          appInfo: () async => const AppInfo(
              versionName: '1',
              versionCode: 1,
              firstInstallMs: 2,
              lastUpdateMs: 2));
      final linked = await WelcomeController.forLaunch(real, fresh,
          openedByLink: () async => true);
      addTearDown(linked.dispose);
      expect(linked.showing, isFalse);

      final next = await WelcomeController.forLaunch(
          real, await real.readLaunch(),
          openedByLink: () async => false);
      addTearDown(next.dispose);
      expect(next.firstRun, isTrue);
    });

    test('a link waits for the app and is opened once, the latest', () {
      var ready = false;
      final opened = <String?>[];
      final hold =
          DeepLinkHold(ready: () => ready, open: (l) => opened.add(l.id));
      DeepLink link(String id) =>
          DeepLink(route: DeepLinkRoute.track, id: id);

      hold.add(link('a'));
      hold.add(link('b'));
      hold.flush();
      expect(opened, isEmpty);
      ready = true;
      hold.flush();
      hold.flush();
      expect(opened, ['b']);
      hold.add(link('c'));
      expect(opened, ['b', 'c']);
    });
  });
}
