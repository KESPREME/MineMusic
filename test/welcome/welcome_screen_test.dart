import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/main.dart' show materialYouTheme;
import 'package:music_streaming_app/presentation/welcome/ribbon.dart';
import 'package:music_streaming_app/presentation/welcome/welcome_screen.dart';
import 'package:music_streaming_app/presentation/welcome/welcome_stage.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ThemeProvider themes;
  late List<String> log;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    themes = ThemeProvider();
    log = [];
  });

  Future<void> open(
    WidgetTester tester, {
    int page = 0,
    bool still = false,
    double text = 1,
    Size size = const Size(412, 892),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mine_music/app'), (_) async => null);
    await themes.initialize();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider(create: (_) => AccentController()),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, t, _) => MaterialApp(
          theme: t.isMaterialYou
              ? materialYouTheme(t,
                  platform: Brightness.dark,
                  accent: Colors.orange,
                  glassRendering: t.glassRendering)
              : GlassTheme.build(Colors.orange),
          builder: (context, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                disableAnimations: still, textScaler: TextScaler.linear(text)),
            child: WelcomeScreen(
              initialPage: page,
              onPage: (p) => log.add('page $p'),
              onRevealApp: () => log.add('reveal'),
              onDone: ({required skipped}) async =>
                  log.add(skipped ? 'skipped' : 'done'),
            ),
          ),
          home: const SizedBox(),
        ),
      ),
    ));
    await tester.pump();
  }

  Future<void> turn(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(Motion.ambient);
    await tester.pump(Motion.fast);
  }

  testWidgets('Next walks to the end, and the app is there before it is done',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Show me around'));
    await turn(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Next'));
      await turn(tester);
    }
    expect(log, ['page 1', 'page 2', 'page 3', 'page 4']);
    log.clear();
    expect(find.bySemanticsLabel('Skip the introduction').hitTestable(),
        findsNothing);
    await tester.tap(find.text('Start listening'));
    await tester.pump();
    expect(log, ['reveal']);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(log, ['reveal', 'done']);
  });

  testWidgets('Skip leaves from any page, once', (tester) async {
    await open(tester, page: 1);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.tap(find.text('Skip'), warnIfMissed: false);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(log, ['reveal', 'skipped']);
  });

  testWidgets('back goes one page back, and is not ours on the first',
      (tester) async {
    await open(tester, page: 1);
    expect(tester.state<WelcomeScreenState>(find.byType(WelcomeScreen)).back(), isTrue);
    await turn(tester);
    expect(log, ['page 0']);
    expect(tester.state<WelcomeScreenState>(find.byType(WelcomeScreen)).back(), isFalse);
  });

  testWidgets('choosing a look applies and keeps it', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, page: WelcomePage.look);
    expect(themes.isGlassmorphism, isTrue);
    await tester.tap(find.bySemanticsLabel('Material You'));
    await turn(tester);
    expect(themes.isMaterialYou, isTrue);
    await tester.tap(find.text('Light'));
    await turn(tester);
    expect(themes.m3Appearance, M3Appearance.light);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('app_theme_mode'), AppThemeMode.materialYou.index);
    semantics.dispose();
  });

  testWidgets('a tap anywhere on a phone chooses it', (tester) async {
    await open(tester, page: WelcomePage.look, size: const Size(360, 792));
    await turn(tester);
    await tester.tapAt(const Offset(263, 267));
    await turn(tester);
    expect(themes.isMaterialYou, isTrue);
  });

  testWidgets('the crossfader can be moved without a finger', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, page: WelcomePage.mix, still: true);
    final fader = find.bySemanticsLabel('Crossfader between two songs');
    expect(tester.getSemantics(fader),
        matchesSemantics(
            label: 'Crossfader between two songs',
            value: '50 percent',
            increasedValue: '60 percent',
            decreasedValue: '40 percent',
            isSlider: true,
            hasIncreaseAction: true,
            hasDecreaseAction: true,
            hasTapAction: true,
            hasScrollLeftAction: true,
            hasScrollRightAction: true));
    semantics.dispose();
  });

  for (var page = 0; page < WelcomePage.count; page++) {
    testWidgets('page $page asks for no frames once it is left alone',
        (tester) async {
      await open(tester, page: page);
      for (var i = 0; i < 300; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('page $page is a still picture with reduced motion',
        (tester) async {
      await open(tester, page: page, still: true);
      await tester.pump(Motion.ambient);
      await tester.pump(Motion.ambient);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    for (final material in [false, true]) {
      testWidgets(
          'page $page fits a small phone with large words, '
          '${material ? 'Material You' : 'Liquid Glass'}', (tester) async {
        if (material) await themes.switchTheme(AppThemeMode.materialYou);
        await open(tester, page: page, text: 2, size: const Size(320, 568));
        await turn(tester);
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('the beats fall in step in the middle and only there', () {
    expect(beatLock(0), 0);
    expect(beatLock(.5), 1);
    expect(beatLock(1), 0);
  });

  test('every pose ends where the next one starts', () {
    final a = RibbonPose.blank()..copyFrom(RibbonPose.mark);
    final b = RibbonPose.blank()
      ..copyFrom(RibbonPose.mark)
      ..place(3, const Offset(10, 20));
    final m = RibbonPose.blank()..flow(a, b, 0);
    expect(m.ax, a.ax);
    m.flow(a, b, 1);
    expect(m.by, b.by);
  });
}
