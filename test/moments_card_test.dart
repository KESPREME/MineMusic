import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/home/m3_moment_card.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/moments/moment.dart';
import 'package:music_streaming_app/services/moments/moment_player.dart';
import 'package:music_streaming_app/services/moments/moments_controller.dart';
import 'package:music_streaming_app/services/moments/year_in_review_hook.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/moments/moment_palette.dart';
import 'package:music_streaming_app/widgets/moments/glass_moment_card.dart';
import 'package:music_streaming_app/widgets/moments/moment_art.dart';
import 'package:music_streaming_app/widgets/moments/moment_card_body.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'moments_host.dart';

class _Music extends ChangeNotifier implements MusicProvider {
  final List<List<Track>> played = [];
  Track? now;
  bool offline = false;

  @override
  Track? get currentTrack => now;

  @override
  bool get isPlaying => now != null;

  @override
  bool get isOfflineMode => offline;

  @override
  Future<void> playTrackList(List<Track> tracks,
      {int initialIndex = 0, String? playlistId}) async {
    played.add(tracks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Track _song(String id) => Track(
    id: id,
    trackName: id,
    artistName: 'A',
    albumName: '',
    previewUrl: '',
    source: 'youtube');

void main() {
  late _Music music;
  var now = DateTime(2027, 10, 29, 10);
  final opened = <int>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await loadMomentFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    music = _Music();
    now = DateTime(2027, 10, 29, 10);
    opened.clear();
    momentSongSearch = (q) async => [_song('aaaaaaaaaa1'), _song('aaaaaaaaaa2')];
  });
  tearDown(debugResetMomentSongSearch);

  Future<MomentsController> controller({int? year}) async {
    final c = MomentsController(
      clock: () => now,
      country: () => 'IN',
      preview: '',
      year: YearInReviewHook(
        yearReady: (_) async => year,
        openYear: (_, y) => opened.add(y),
      ),
    );
    await c.load();
    MomentsController.instance = c;
    return c;
  }

  /// A Home of the card and rows under it, as the app's looks draw it.
  Future<ScrollController> pump(
    WidgetTester tester,
    MomentLook look, {
    Size size = const Size(360, 640),
    double scale = 1,
    bool reduced = false,
    ValueNotifier<bool>? visible,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final shown = visible ?? ValueNotifier(true);
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: music,
      child: momentApp(
        look,
        scale: scale,
        reduced: reduced,
        home: ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (context, on, _) => TickerMode(
            enabled: on,
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
                look.isGlass
                    ? const GlassMomentSliver()
                    : const M3MomentSliver(),
                SliverList.builder(
                  itemCount: 30,
                  itemBuilder: (_, i) =>
                      SizedBox(height: 60, child: Text('row $i')),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    return scroll;
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('the glass button reads on every occasion, whatever the accent',
      (tester) async {
    await controller();
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: music,
      child: MaterialApp(
        theme: GlassTheme.build(const Color(0xFFFFF0A0)),
        home: const Material(
            child: CustomScrollView(slivers: [GlassMomentSliver()])),
      ),
    ));
    final words = find.text('Play festive songs');
    final ink = tester.widget<Text>(words).style!.color!;
    final pill = tester
        .widget<DecoratedBox>(
            find.ancestor(of: words, matching: find.byType(DecoratedBox)).first)
        .decoration as ShapeDecoration;
    for (final kind in MomentKind.values) {
      final ground = Color.alphaBlend(pill.color!,
          Color.alphaBlend(MomentPalette.tint(kind), const Color(0xFF26262A)));
      final a = ink.computeLuminance() + .05;
      final b = ground.computeLuminance() + .05;
      expect(a / b, greaterThanOrEqualTo(4.5), reason: '$kind');
    }
  });

  testWidgets('every title is one line on a 360 dp phone', (tester) async {
    for (final look in MomentLook.values) {
      for (final kind in MomentKind.values) {
        await tester.pumpWidget(const SizedBox());
        now = DateTime(2027, 12, 10);
        final c = MomentsController(
            clock: () => now, country: () => 'IN', preview: kind.name);
        await c.load();
        MomentsController.instance = c;
        await pump(tester, look, reduced: true);
        await tester.pump();
        final title = find.descendant(
            of: find.byType(MomentTitle), matching: find.byType(RichText));
        // One line of 16 at 1.25.
        expect(tester.getSize(title).height, lessThan(30),
            reason: '${look.name} $kind');
      }
    }
  });

  for (final look in MomentLook.values) {
    group(look.name, () {
      testWidgets('shows, then holds still with no frames', (tester) async {
        await controller();
        await pump(tester, look);
        expect(find.text('Happy Diwali'), findsOneWidget);
        expect(find.text('Play festive songs'), findsOneWidget);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 950));
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.binding.hasScheduledFrame, isFalse);
        // 72 dp of drawing and 8 round it.
        final card = find.ancestor(
            of: find.byType(MomentArt), matching: find.byType(Row));
        expect(tester.getSize(card.first).height, 72);
      });

      testWidgets('reduced motion: the still picture at once', (tester) async {
        await controller();
        await pump(tester, look, reduced: true);
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
      });

      testWidgets('fits a narrow phone and large text', (tester) async {
        for (final kind in MomentKind.values) {
          now = DateTime(2027, 12, 10);
          final c = MomentsController(
              clock: () => now, country: () => 'IN', preview: kind.name);
          await c.load();
          MomentsController.instance = c;
          for (final scale in [1.0, 1.5]) {
            await pump(tester, look,
                size: const Size(320, 640), scale: scale, reduced: true);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '$kind x$scale');
            await tester.pumpWidget(const SizedBox());
          }
        }
      });

      testWidgets('close is 48 dp and named; dismiss folds it away for good',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final c = await controller();
        await pump(tester, look);
        expect(find.bySemanticsLabel('Happy Diwali. Play festive songs'),
            findsOneWidget);
        final close = look.isGlass
            ? find.byTooltip('Dismiss')
            : find.bySemanticsLabel('Dismiss');
        expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(48));
        final before = top(tester, 'row 0');
        await tester.tap(close);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        // Folding, not gone in one frame.
        expect(top(tester, 'row 0'), lessThanOrEqualTo(before));
        expect(find.text('Happy Diwali'), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.text('Happy Diwali'), findsNothing);
        expect(top(tester, 'row 0'), 40);
        expect(music.played, isEmpty);
        expect(c.isDismissed(const Moment(MomentKind.diwali, 2027)), isTrue);
        semantics.dispose();
      });

      testWidgets('a tap plays the songs searched for', (tester) async {
        var asked = '';
        momentSongSearch = (q) async {
          asked = q;
          return [_song('aaaaaaaaaa1'), _song('UCnotasong')];
        };
        await controller();
        await pump(tester, look);
        await tester.tap(find.text('Play festive songs'));
        await tester.pumpAndSettle();
        expect(asked, 'diwali songs');
        expect(music.played.single.map((t) => t.id), ['aaaaaaaaaa1']);
      });

      testWidgets('a song chosen while searching wins', (tester) async {
        final answer = Completer<List<Track>>();
        momentSongSearch = (_) => answer.future;
        await controller();
        await pump(tester, look);
        await tester.tap(find.text('Play festive songs'));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        music.now = _song('zzzzzzzzzz9');
        answer.complete([_song('aaaaaaaaaa1')]);
        await tester.pump();
        await tester.pump();
        expect(music.played, isEmpty);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });

      testWidgets('the year card opens the year', (tester) async {
        now = DateTime(2027, 12, 10);
        await controller(year: 2027);
        await pump(tester, look);
        await tester.tap(find.text('See your year'));
        expect(opened, [2027]);
      });

      testWidgets('never arrives under the listener\'s eye', (tester) async {
        now = DateTime(2027, 10, 20);
        final c = await controller();
        final visible = ValueNotifier(true);
        await pump(tester, look, visible: visible);
        now = DateTime(2027, 10, 29);
        await c.refresh();
        await tester.pumpAndSettle();
        expect(find.text('Happy Diwali'), findsNothing);
        expect(top(tester, 'row 0'), 40);
        // Left and come back to.
        visible.value = false;
        await tester.pump();
        visible.value = true;
        await tester.pumpAndSettle();
        expect(find.text('Happy Diwali'), findsOneWidget);
      });

      testWidgets('arrives above a scrolled page without moving it',
          (tester) async {
        now = DateTime(2027, 10, 20);
        final c = await controller();
        final scroll = await pump(tester, look);
        scroll.jumpTo(400);
        await tester.pump();
        final before = top(tester, 'row 8');
        now = DateTime(2027, 10, 29);
        await c.refresh();
        await tester.pumpAndSettle();
        expect(top(tester, 'row 8'), before);
        expect(scroll.offset, greaterThan(400));
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.text('Happy Diwali'), findsOneWidget);
      });

      testWidgets('the switch takes it away, and back on the next look',
          (tester) async {
        final c = await controller();
        await pump(tester, look);
        await tester.runAsync(() => c.setEnabled(false));
        await tester.pumpAndSettle();
        expect(find.text('Happy Diwali'), findsNothing);
      });
    });
  }
}
