import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/screens/song_transitions_screen.dart';
import 'package:music_streaming_app/services/transition/beat_model_store.dart';
import 'package:music_streaming_app/services/transition/beat_models.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// THE "BEAT ANALYSIS MODEL" ROW OF SONG TRANSITIONS (AM3).
///
/// The model is downloaded on first use, and the weights come with a licence and a caveat about
/// their training data, so the listener can see what is on the phone, what it is, and where it is
/// at. The row is in the AutoMix section, in the same glass row style as its neighbours.

Future<TransitionSettings> _settings({TransitionStyle style = TransitionStyle.automix}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final s = TransitionSettings();
  await s.load();
  await s.setEnabled(true);
  await s.setStyle(style);
  return s;
}

Widget _app(TransitionSettings s, BeatModels? m) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: SongTransitionsScreen(settings: s, beatModels: m),
    );

Future<void> _tall(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

BeatModels _models({bool supported = true, Directory? dir}) => BeatModels.create(
      wanted: () => false,
      networkOk: () async => false,
      thermalSevere: () async => false,
      directory: () async => dir ?? Directory.systemTemp.createTempSync('beatrow'),
      supported: supported,
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('AutoMix shows the row, with the licence and the training-data caveat', (tester) async {
    await _tall(tester);
    final m = _models();
    await tester.pumpWidget(_app(await _settings(), m));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Beat analysis model'), findsOneWidget);
    expect(find.textContaining('MIT'), findsOneWidget);
    expect(find.textContaining('copyrighted'), findsOneWidget);
    m.dispose();
  });

  testWidgets('crossfade does not show it: there is no model for a plain fade', (tester) async {
    await _tall(tester);
    final m = _models();
    await tester.pumpWidget(_app(await _settings(style: TransitionStyle.crossfade), m));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Beat analysis model'), findsNothing);
    m.dispose();
  });

  testWidgets('a platform without the network (and a bare screen with no provider) hides it', (tester) async {
    await _tall(tester);
    final m = _models(supported: false);
    await tester.pumpWidget(_app(await _settings(), m));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Beat analysis model'), findsNothing);
    m.dispose();

    await tester.pumpWidget(_app(await _settings(), null));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Beat analysis model'), findsNothing);
  });

  testWidgets('the status follows the store: waiting, downloading with a percentage, ready', (tester) async {
    await _tall(tester);
    final m = _models();
    await tester.pumpWidget(_app(await _settings(), m));
    await tester.pump(const Duration(milliseconds: 400));

    // Not fetched yet: it comes with the next song.
    expect(find.text('Not downloaded'), findsOneWidget);

    m.store.state.value = const BeatModelState(BeatModelPhase.missing, totalBytes: 100, why: 'network');
    await tester.pump();
    expect(find.text('Waiting for Wi-Fi'), findsOneWidget);

    m.store.state.value = const BeatModelState(BeatModelPhase.missing, totalBytes: 100, why: 'thermal');
    await tester.pump();
    expect(find.text('Waiting, phone is hot'), findsOneWidget);

    m.store.state.value =
        const BeatModelState(BeatModelPhase.downloading, receivedBytes: 42, totalBytes: 100);
    await tester.pump();
    expect(find.text('Downloading 42%'), findsOneWidget);

    m.store.state.value = const BeatModelState(BeatModelPhase.failed, totalBytes: 100, why: 'retry');
    await tester.pump();
    expect(find.text('Will retry'), findsOneWidget);

    m.store.state.value =
        const BeatModelState(BeatModelPhase.ready, receivedBytes: 100, totalBytes: 100);
    await tester.pump();
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Downloading 42%'), findsNothing);
    m.dispose();
  });
}
