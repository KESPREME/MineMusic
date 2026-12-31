// The update experience in both themes: every state, reduced motion, large
// text on a narrow phone, which sheets a theme gets, what rebuilds while a
// download runs, and what a screen reader hears.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/more/m3_release_notes.dart';
import 'package:music_streaming_app/m3/pages/more/m3_update_hero.dart';
import 'package:music_streaming_app/m3/pages/more/m3_update_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/software_update_screen.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/settings/update_notice.dart';
import 'package:music_streaming_app/widgets/update/release_notes_view.dart';
import 'package:music_streaming_app/widgets/update/update_actions.dart';
import 'package:music_streaming_app/widgets/update/update_hero.dart';
import 'package:music_streaming_app/widgets/update/update_sheets.dart';
import 'package:provider/provider.dart';

import 'update_fakes.dart';

enum Skin { glass, amoled, m3Light, m3Dark }

extension on Skin {
  bool get m3 => this == Skin.m3Light || this == Skin.m3Dark;

  ThemeData get theme => switch (this) {
        Skin.glass => GlassTheme.build(AccentColors.peach),
        Skin.amoled => GlassTheme.build(AccentColors.peach, amoled: true),
        _ => M3Theme.build(
            scheme: schemeFromSeed(M3Color.fallbackSeed,
                this == Skin.m3Light ? Brightness.light : Brightness.dark),
            black: false),
      };
}

class _Themes extends ThemeProvider {
  _Themes(this.material);
  final bool material;
  @override
  bool get isMaterialYou => material;
}

DateTime _now() => DateTime.utc(2026, 10, 20, 12);

Future<void> pumpUpdate(
  WidgetTester tester,
  Widget home, {
  Skin skin = Skin.glass,
  bool reduced = false,
  double scale = 1,
  Size size = const Size(420, 3000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<ThemeProvider>(
    create: (_) => _Themes(skin.m3),
    child: MaterialApp(
      theme: skin.theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  ));
  await tester.pump(const Duration(milliseconds: 1500));
}

Widget page(Skin skin, FakeUpdates svc) => skin.m3
    ? M3UpdatePage(service: svc, now: _now)
    : SoftwareUpdateScreen(service: svc, now: _now);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens the prompt or What's new from a button, as the coordinator would.
Future<void> openSheet(
  WidgetTester tester,
  FakeUpdates svc, {
  required bool whatsNew,
  Skin skin = Skin.glass,
  bool reduced = false,
  double scale = 1,
  Size size = const Size(420, 900),
}) async {
  await pumpUpdate(
    tester,
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => whatsNew
              ? showWhatsNewSheet(context, svc)
              : showUpdatePromptSheet(context, svc),
          child: const Text('open'),
        ),
      ),
    ),
    skin: skin,
    reduced: reduced,
    scale: scale,
    size: size,
  );
  await tester.tap(find.text('open'));
  await settle(tester);
}

/// Every word on screen, the spans of rich text included.
Iterable<String> words(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((t) => t.text.toPlainText());

List<String> liveLabels(WidgetTester tester) => [
      for (final node in find.semantics
          .byPredicate(
              (n) => n.getSemanticsData().flagsCollection.isLiveRegion)
          .evaluate())
        node.label,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final skin in Skin.values) {
    group(skin.name, () {
      testWidgets('walks every state on one page without breaking',
          (tester) async {
        final svc = FakeUpdates();
        await pumpUpdate(tester, page(skin, svc), skin: skin);
        final hero = skin.m3 ? M3UpdateHero : UpdateHero;
        final element = tester.element(find.byType(hero));
        for (final MapEntry(:key, :value) in everyState().entries) {
          svc.set(value);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: key);
          // One hero the whole way: it changes, it is never replaced.
          expect(tester.element(find.byType(hero)), same(element),
              reason: key);
          final rail = find.byKey(const ValueKey('update_journey'));
          final inJourney = value.release != null;
          expect(rail, inJourney ? findsOneWidget : findsNothing, reason: key);
        }
      });

      testWidgets('every state is still with animations off', (tester) async {
        final svc = FakeUpdates();
        await pumpUpdate(tester, page(skin, svc), skin: skin, reduced: true);
        for (final MapEntry(:key, :value) in everyState().entries) {
          svc.set(value);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.binding.hasScheduledFrame, isFalse, reason: key);
          expect(tester.takeException(), isNull, reason: key);
        }
      });

      testWidgets('every state fits 320 wide at double text', (tester) async {
        final svc = FakeUpdates();
        await pumpUpdate(tester, page(skin, svc),
            skin: skin, scale: 2, size: const Size(320, 6000));
        for (final MapEntry(:key, :value) in everyState().entries) {
          svc.set(value);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: key);
        }
      });

      for (final whatsNew in [false, true]) {
        testWidgets(
            '${whatsNew ? 'What\u2019s new' : 'the prompt'} sheet fits a small '
            'phone with double text', (tester) async {
          final svc = FakeUpdates(UpdateState(
              status: UpdateStatus.available,
              release: offered(notes: longNotes)))
            ..news = offered(notes: longNotes);
          await openSheet(tester, svc,
              whatsNew: whatsNew,
              skin: skin,
              scale: 2,
              size: const Size(320, 640));
          expect(tester.takeException(), isNull);
          if (!whatsNew) {
            for (final MapEntry(:key, :value) in everyState().entries) {
              if (value.release == null) continue;
              svc.set(value);
              await settle(tester);
              expect(tester.takeException(), isNull, reason: key);
            }
          }
        });
      }

      testWidgets('the sheets are the theme\u2019s own', (tester) async {
        final svc = FakeUpdates(UpdateState(
            status: UpdateStatus.available, release: offered()));
        await openSheet(tester, svc, whatsNew: false, skin: skin);
        expect(find.byType(M3UpdateHero), skin.m3 ? findsOneWidget : findsNothing);
        expect(find.byType(UpdateHero), skin.m3 ? findsNothing : findsOneWidget);
        expect(find.text('Update now'), findsOneWidget);
        expect(find.text('Later'), findsOneWidget);
        await tester.tap(find.text('Skip this version'));
        await settle(tester);
        expect(svc.skips, 1);
        expect(find.text('Update now'), findsNothing);
      });

      testWidgets('the prompt carries on as the progress', (tester) async {
        final svc = FakeUpdates(UpdateState(
            status: UpdateStatus.available, release: offered()));
        await openSheet(tester, svc, whatsNew: false, skin: skin);
        svc.set(downloading(0.5));
        await settle(tester);
        expect(find.textContaining('50%'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
      });

      testWidgets('long notes fold, open, and show no markup', (tester) async {
        final svc = FakeUpdates(UpdateState(
            status: UpdateStatus.available,
            release: offered(notes: longNotes)));
        await pumpUpdate(tester, page(skin, svc),
            skin: skin, size: const Size(320, 9000));
        const last = 'The very last change in the list';
        expect(words(tester), isNot(contains(last)));
        await tester.tap(find.byKey(const ValueKey('notes_show_all')));
        await settle(tester);
        expect(words(tester), contains(last));
        expect(words(tester).where((w) => w.contains('*')), isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('only the figures move while it downloads', (tester) async {
        final release = offered(notes: longNotes);
        final svc = FakeUpdates(downloading(0.1, release: release));
        await pumpUpdate(tester, page(skin, svc), skin: skin);
        final heavy = <Type>{
          skin.m3 ? M3ReleaseNotes : ReleaseNotesView,
          skin.m3 ? M3UpdatePage : SoftwareUpdateScreen,
          CustomScrollView,
        };
        var rebuilt = 0;
        var figures = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (heavy.contains(element.widget.runtimeType)) rebuilt++;
          if (element.widget is Text &&
              ((element.widget as Text).data?.contains('%') ?? false)) {
            figures++;
          }
        };
        for (var i = 2; i <= 9; i++) {
          svc.set(downloading(i / 10, release: release));
          await tester.pump(const Duration(milliseconds: 100));
        }
        debugOnRebuildDirtyWidget = null;
        expect(rebuilt, 0);
        expect(figures, greaterThan(0));
        expect(find.textContaining('90%'), findsOneWidget);
      });

      testWidgets('one live region, heard in quarters', (tester) async {
        final handle = tester.ensureSemantics();
        final svc = FakeUpdates(downloading(0.3));
        await pumpUpdate(tester, page(skin, svc), skin: skin);
        expect(liveLabels(tester), ['Downloading 1.1.0, 25%']);
        svc.set(downloading(0.45));
        await settle(tester);
        expect(liveLabels(tester), ['Downloading 1.1.0, 25%']);
        svc.set(downloading(0.55));
        await settle(tester);
        expect(liveLabels(tester), ['Downloading 1.1.0, 50%']);
        svc.set(everyState()['ready']!);
        await settle(tester);
        expect(liveLabels(tester).single, startsWith('Ready to install'));
        handle.dispose();
      });

      testWidgets('what can be pressed is 48 dp', (tester) async {
        final handle = tester.ensureSemantics();
        final svc = FakeUpdates(UpdateState(
            status: UpdateStatus.available,
            release: offered(notes: longNotes)));
        await openSheet(tester, svc, whatsNew: false, skin: skin);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        handle.dispose();
      });
    });
  }

  testWidgets('the glass button\u2019s fill glides between ticks',
      (tester) async {
    final svc = FakeUpdates(downloading(0.2));
    await pumpUpdate(tester, page(Skin.glass, svc));
    final fill = tester
        .widget<UpdateActionButton>(find.byType(UpdateActionButton))
        .live!;
    expect(fill.value, 0.2);
    svc.set(downloading(0.6));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(fill.value, inExclusiveRange(0.2, 0.6));
    await settle(tester);
    expect(fill.value, closeTo(0.6, 1e-9));
    // A dropped connection holds it where it is.
    svc.set(downloading(0.6, reconnecting: true));
    await settle(tester);
    expect(fill.value, closeTo(0.6, 1e-9));
    expect(find.textContaining('Connection lost'), findsOneWidget);
  });

  group('the glass Settings notice', () {
    Future<void> pumpNotice(WidgetTester tester, FakeUpdates svc,
            {double scale = 1, double width = 420}) =>
        pumpUpdate(
          tester,
          Scaffold(body: ListView(children: [UpdateNotice(service: svc)])),
          scale: scale,
          size: Size(width, 900),
        );

    testWidgets('is there only for an update, and follows it', (tester) async {
      final svc = FakeUpdates(
          const UpdateState(status: UpdateStatus.upToDate));
      await pumpNotice(tester, svc);
      expect(find.textContaining('Update'), findsNothing);
      svc.set(UpdateState(status: UpdateStatus.available, release: offered()));
      await settle(tester);
      expect(find.text('Update available'), findsOneWidget);
      expect(find.textContaining('Mine Music 1.1.0'), findsOneWidget);
      svc.set(downloading(0.42));
      await settle(tester);
      expect(find.textContaining('42%'), findsOneWidget);
      svc.set(everyState()['ready']!);
      await settle(tester);
      expect(find.text('Ready to install'), findsOneWidget);
    });

    testWidgets('fits, and rebuilds only its line while downloading',
        (tester) async {
      final svc = FakeUpdates(downloading(0.1));
      await pumpNotice(tester, svc, scale: 2, width: 320);
      expect(tester.takeException(), isNull);
      var cards = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is UpdateNotice || element.widget is AnimatedSize) {
          cards++;
        }
      };
      for (var i = 2; i <= 9; i++) {
        svc.set(downloading(i / 10));
        await tester.pump(const Duration(milliseconds: 100));
      }
      debugOnRebuildDirtyWidget = null;
      expect(cards, 0);
      expect(find.textContaining('90%'), findsOneWidget);
    });
  });
}
