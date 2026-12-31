// A song change, mix or not, is one moment (Material You).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_wavy_seek_bar.dart';
import 'package:music_streaming_app/m3/player/m3_player_deck.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';

import '../handoff_stage.dart';
import 'host.dart';

StageProvider _stage() => StageProvider(
      outgoing: stageTrack('a', 'One', 'Someone'),
      incoming: stageTrack('b', 'Two', 'Someone else'),
    );

/// The seek bar and times of the player, fed as the screen feeds them.
class _Deck extends StatelessWidget {
  const _Deck(this.stage, this.position);

  final StageProvider stage;
  final ValueNotifier<Duration> position;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            height: 72,
            child: M3PlayerSeek(
              provider: stage,
              position: position,
              trackId: stage.track.id,
              duration: stage.total,
              playing: stage.playing,
              handover: stage.handovers.value?.serial,
              timeLine: 16,
              onSeek: (_) {},
            ),
          ),
        ),
      );
}

Future<void> _frames(WidgetTester tester, [int count = 40]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
}

M3WavySeekBarState _bar(WidgetTester tester) =>
    tester.state<M3WavySeekBarState>(find.byType(M3WavySeekBar));

void main() {
  setUpAll(mockStagePlugins);

  testWidgets('the wave keeps moving through a mix, near either end too',
      (tester) async {
    final stage = _stage();
    addTearDown(stage.close);
    final position = ValueNotifier(const Duration(minutes: 3, seconds: 15));
    stage.at = position.value;
    Future<void> show() => pumpHost(tester, _Deck(stage, position));
    Future<void> at(Duration to) async {
      position.value = to;
      await _frames(tester);
    }

    // Near the end of the song, with nothing mixing: it lies down.
    await show();
    await _frames(tester);
    expect(_bar(tester).debugAmplitude, 0);

    // In a plain crossfade as well.
    stage.mixing(.2, isMix: false);
    await _frames(tester);
    expect(_bar(tester).debugAmplitude, 1);

    // Mixing: up, and moving.
    stage.mixing(.3);
    await _frames(tester);
    expect(_bar(tester).debugAmplitude, 1);
    final phase = _bar(tester).debugPhase;
    await tester.pump(const Duration(milliseconds: 100));
    expect(_bar(tester).debugPhase, isNot(phase));

    // Over to the next song, a few seconds in.
    stage.handOff(position: const Duration(seconds: 5));
    position.value = stage.at;
    await show();
    await _frames(tester);
    expect(_bar(tester).debugAmplitude, 1);

    // The mix ends that near the start: no lying down to rise again.
    stage.idle();
    await at(const Duration(seconds: 7));
    expect(_bar(tester).debugAmplitude, 1);

    // The end of this one is an end like any other.
    await at(const Duration(minutes: 1));
    expect(_bar(tester).debugAmplitude, 1);
    await at(const Duration(minutes: 3, seconds: 15));
    expect(_bar(tester).debugAmplitude, 0);

    // Paused, mixing or not, it lies still.
    stage
      ..mixing(.3)
      ..playing = false;
    await show();
    await _frames(tester);
    expect(_bar(tester).debugAmplitude, 0);
    final still = _bar(tester).debugPhase;
    await tester.pump(const Duration(milliseconds: 100));
    expect(_bar(tester).debugPhase, still);
  });

  test('a mix is one only while it is a mix and the old song is heard', () {
    const on = TransitionUiState(phase: TransitionPhase.fading, isMix: true);
    expect(on.isMixing, isTrue);
    for (final off in const [
      TransitionUiState.idle,
      TransitionUiState(phase: TransitionPhase.arming, isMix: true),
      TransitionUiState(phase: TransitionPhase.fading),
      TransitionUiState(
          phase: TransitionPhase.fading, isMix: true, outgoingGone: true),
    ]) {
      expect(off.isMixing, isFalse);
    }
  });

  testWidgets('both themes say Mixing at the same times', (tester) async {
    final stage = _stage();
    addTearDown(stage.close);
    final position = ValueNotifier(stage.at);
    await pumpHost(
      tester,
      Column(
        children: [
          Expanded(child: _Deck(stage, position)),
          Material(
            child: MixLabel(
                state: stage.transitionState,
                style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
    final said = find.text('Mixing');
    for (final (state, mixing) in const [
      // Two decks, before and after the handoff.
      (
        TransitionUiState(phase: TransitionPhase.fading, isMix: true),
        true
      ),
      (
        TransitionUiState(
            phase: TransitionPhase.fading, isMix: true, handedOff: true),
        true
      ),
      // Native: the old song is gone before the mix is.
      (
        TransitionUiState(
            phase: TransitionPhase.fading, isMix: true, outgoingGone: true),
        false
      ),
      // A plain crossfade.
      (TransitionUiState(phase: TransitionPhase.fading), false),
      (TransitionUiState.idle, false),
    ]) {
      stage.transitions.ui.value = state;
      await _frames(tester);
      // MixLabel draws its halo as a second copy of the words.
      expect(
          find.descendant(of: find.byType(M3PlayerSeek), matching: said),
          mixing ? findsOneWidget : findsNothing,
          reason: '$state');
      expect(find.descendant(of: find.byType(MixLabel), matching: said),
          mixing ? findsWidgets : findsNothing,
          reason: '$state');
    }
  });

  testWidgets('an unknown length shows no end time, and keeps its place',
      (tester) async {
    final stage = _stage()..total = Duration.zero;
    addTearDown(stage.close);
    final position = ValueNotifier(Duration.zero);
    Future<void> show() => pumpHost(tester, _Deck(stage, position));
    await show();
    expect(
        find.ancestor(
            of: find.text('-0:00'),
            matching:
                find.byWidgetPredicate((w) => w is Visibility && !w.visible)),
        findsOneWidget);
    final start = tester.getRect(find.text('0:00'));

    stage.total = const Duration(minutes: 3);
    await show();
    expect(find.text('-3:00'), findsOneWidget);
    expect(tester.getRect(find.text('0:00')), start);
  });
}
