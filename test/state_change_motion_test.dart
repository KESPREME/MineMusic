import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/screens/song_transitions_screen.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/widgets/accent_settings_card.dart';
import 'package:music_streaming_app/widgets/jelly_press.dart';
import 'package:music_streaming_app/widgets/liquid_switch.dart';
import 'package:music_streaming_app/widgets/settings/settings_segmented.dart';
import 'package:music_streaming_app/widgets/update/update_actions.dart';
import 'package:music_streaming_app/widgets/update/update_copy.dart';
import 'package:music_streaming_app/widgets/update/update_hero.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/motion_sampling.dart';

/// INVARIANT 16: a state change or a layout swap never overshoots.
///
/// `Curves.easeOutBack` clears its target at ~60% of the clock and spends the
/// rest unwinding, so a thumb that moved to its new side "arrives early" and
/// then drifts back. These tests sample the animated value frame by frame and
/// pin the shape: from where it was, monotonic, never past the target, on the
/// target at the end of the SAME duration it had before.
///
/// The press-release overshoots that stay (the switch thumb's width, the like
/// star's pop) are pinned too, as a single small swing.
Widget _host(Widget child) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: Center(child: child)),
    );

/// The Align a (implicit) AnimatedAlign builds: its alignment is the animated
/// value.
double Function() _alignX(WidgetTester tester) => () => tester
    .widget<Align>(find.descendant(
        of: find.byType(AnimatedAlign), matching: find.byType(Align)).first)
    .alignment
    .resolve(TextDirection.ltr)
    .x;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('SettingsSegmented thumb', () {
    Widget segmented(int selected) => _host(SizedBox(
          width: 300,
          child: SettingsSegmented<int>(
            options: const [(0, 'Auto'), (1, 'Glass'), (2, 'Frosted')],
            selected: selected,
            onChanged: (_) {},
          ),
        ));

    testWidgets('slides to the last segment without passing it', (tester) async {
      await tester.pumpWidget(segmented(0));
      await tester.pumpWidget(segmented(2));
      await tester.pump();
      final s = await sampleOver(
          tester, const Duration(milliseconds: 340), _alignX(tester));
      expectMonotonic(s, from: -1, to: 1);
    });

    testWidgets('slides back to the first segment without passing it', (tester) async {
      await tester.pumpWidget(segmented(2));
      await tester.pumpWidget(segmented(0));
      await tester.pump();
      final s = await sampleOver(
          tester, const Duration(milliseconds: 340), _alignX(tester));
      expectMonotonic(s, from: 1, to: -1);
    });
  });

  group('LiquidSwitch', () {
    Widget switchOf(bool value) =>
        _host(LiquidSwitch(value: value, onChanged: (_) {}));

    testWidgets('the thumb crosses the track without passing the far edge', (tester) async {
      await tester.pumpWidget(switchOf(false));
      await tester.pumpWidget(switchOf(true));
      await tester.pump();
      final s = await sampleOver(
          tester, const Duration(milliseconds: 260), _alignX(tester));
      expectMonotonic(s, from: -1, to: 1);
    });

    testWidgets('and back, without passing the near edge', (tester) async {
      await tester.pumpWidget(switchOf(true));
      await tester.pumpWidget(switchOf(false));
      await tester.pump();
      final s = await sampleOver(
          tester, const Duration(milliseconds: 260), _alignX(tester));
      expectMonotonic(s, from: 1, to: -1);
    });

    testWidgets('KEPT: on release the held thumb narrows back past rest once, by a hair',
        (tester) async {
      await tester.pumpWidget(switchOf(false));
      // The thumb is the second AnimatedContainer (the track is the first); its
      // own box includes the 3dp margin, so measure the painted body.
      final thumb = find.descendant(
          of: find
              .descendant(
                  of: find.byType(LiquidSwitch),
                  matching: find.byType(AnimatedContainer))
              .at(1),
          matching: find.byType(DecoratedBox));
      final hold =
          await tester.startGesture(tester.getCenter(find.byType(LiquidSwitch)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getSize(thumb).width, closeTo(LiquidSwitch.heldThumb, 0.5));

      await hold.up();
      await tester.pump();
      final s = await sampleOver(tester, const Duration(milliseconds: 260),
          () => tester.getSize(thumb).width);
      expectSingleSmallOvershoot(s,
          from: LiquidSwitch.heldThumb,
          to: LiquidSwitch.restThumb,
          maxFraction: 0.09);
    });
  });

  group('Accent swatches', () {
    testWidgets('the picked swatch grows to its size and the old one shrinks, neither overshoots',
        (tester) async {
      // The card's SwitchListTile sits in a coloured DecoratedBox, which trips a
      // debug-only ink warning (also tolerated in settings_revamp_test).
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('ListTile background color')) return;
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);
      final accent = AccentController();
      addTearDown(accent.dispose);
      await tester.pumpWidget(ChangeNotifierProvider<AccentController>.value(
        value: accent,
        child: _host(const SizedBox(width: 420, child: AccentSettingsCard())),
      ));
      await tester.pump();

      final dots = find.descendant(
          of: find.byType(JellyPress), matching: find.byType(AnimatedContainer));
      double size(int i) => tester.getSize(dots.at(i)).width;
      final selectedBefore = [
        for (var i = 0; i < 6; i++)
          if (size(i) > 35) i
      ];
      expect(selectedBefore, hasLength(1));
      final from = selectedBefore.single;
      final to = from == 3 ? 4 : 3;

      await tester.tap(find.byType(JellyPress).at(to));
      await tester.pump();
      final entering = await sampleOver(
          tester, const Duration(milliseconds: 200), () => size(to));
      expectMonotonic(entering, from: 32, to: 38);

      // The swatch that was picked shrinks the other way, in the same beat.
      await tester.tap(find.byType(JellyPress).at(from));
      await tester.pump();
      final leaving = await sampleOver(
          tester, const Duration(milliseconds: 200), () => size(to));
      expectMonotonic(leaving, from: 38, to: 32);
    });
  });

  group('Song Transitions style cards', () {
    testWidgets('the check scales in and out without passing either size',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settings = TransitionSettings();
      await settings.load();
      await settings.setEnabled(true);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: SongTransitionsScreen(settings: settings),
      ));

      List<double> scales() => [
            for (final e in tester.widgetList<ScaleTransition>(find.ancestor(
                of: find.byIcon(Icons.check_circle_rounded),
                matching: find.byType(ScaleTransition))))
              e.scale.value
          ];

      await tester.tap(find.text('AutoMix').first);
      await tester.pump();
      final samples = <double>[];
      var elapsed = Duration.zero;
      while (elapsed < const Duration(milliseconds: 220)) {
        samples.addAll(scales());
        await tester.pump(const Duration(milliseconds: 8));
        elapsed += const Duration(milliseconds: 8);
      }
      samples.addAll(scales());
      expect(samples, isNotEmpty);
      for (final v in samples) {
        expect(v, inInclusiveRange(0.6 - 1e-6, 1.0 + 1e-6),
            reason: 'a check scaled to $v: past 1.0 on the way in, or below 0.6 on the way out');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Software update', () {
    testWidgets('the action button label swaps in without passing full size', (tester) async {
      Widget button(String label, UpdateAction a) => _host(SizedBox(
            width: 320,
            child: UpdateActionButton(
              copy: UpdateCopy(
                  title: 't', subtitle: 's', action: a, actionLabel: label),
              onPressed: () {},
            ),
          ));
      await tester.pumpWidget(button('Check for updates', UpdateAction.check));
      await tester.pumpWidget(button('Download', UpdateAction.download));
      await tester.pump();

      double enteringScale() {
        final entering = find.ancestor(
            of: find.text('Download'), matching: find.byType(ScaleTransition));
        return tester.widget<ScaleTransition>(entering.first).scale.value;
      }

      final s = await sampleOver(
          tester, const Duration(milliseconds: 240), enteringScale);
      expectMonotonic(s, from: 0.92, to: 1.0);
    });

    testWidgets('the status badge scales in and out without passing its size', (tester) async {
      Widget hero(UpdateStatus status) => _host(UpdateHero(
            status: status,
            progress: 0,
            tone: UpdateTone.neutral,
          ));
      double badge() => tester
          .widget<ScaleTransition>(find
              .ancestor(
                  of: find.byIcon(Icons.check_rounded),
                  matching: find.byType(ScaleTransition))
              .first)
          .scale
          .value;

      await tester.pumpWidget(hero(UpdateStatus.checking));
      await tester.pumpWidget(hero(UpdateStatus.upToDate));
      await tester.pump();
      final appears =
          await sampleOver(tester, const Duration(milliseconds: 380), badge);
      expectMonotonic(appears, from: 0, to: 1);

      await tester.pumpWidget(hero(UpdateStatus.checking));
      await tester.pump();
      final goes =
          await sampleOver(tester, const Duration(milliseconds: 380), badge);
      expectMonotonic(goes, from: 1, to: 0);
    });
  });
}
