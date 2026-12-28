// AM5-A bug 2: the player stuck at -0:00 while the next song is already playing.
//
// In a native mix the player stays on the OUTGOING item until it ends, so its clock ran into -0:00
// and sat there (title still on the old song) while the incoming song was audible. From the engine's
// handoff the provider shows the incoming song and its real position until the player is on it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_handoff.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist $id',
      albumName: 'Album',
      previewUrl: '',
      durationMs: 100000,
    );

// A 100 s song; the mix takes over at 93.75 s and runs 6 s; the incoming song starts at its 0 s and
// the clipped item resumes it at 9.123 s.
const _handoff = NativeHandoff(
  outgoingId: 'a',
  incomingId: 'b',
  takeoverMs: 93750,
  cueMs: 0,
  resumeMs: 9123,
  mixMs: 6000,
  incomingDurationMs: 100000,
);

Duration _ms(int v) => Duration(milliseconds: v);

String _remaining(Duration dur, Duration pos) {
  final left = dur > pos ? dur - pos : Duration.zero;
  final s = left.inSeconds;
  return '-${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the incoming song at a changing speed (v4)', () {
    // Linear down, exp, then held: the shapes a plan's rate envelope can take.
    const rate = MixEnvelope([
      MixPoint(1000, 1.08),
      MixPoint(6000, 1.04),
      MixPoint(12000, 1.0, MixCurve.exp),
    ]);

    double numeric(double t) {
      var sum = 0.0;
      const step = 0.25;
      for (var x = 0.0; x < t; x += step) {
        final d = (t - x) < step ? t - x : step;
        sum += rate.valueAt(x + d / 2) * d;
      }
      return sum;
    }

    test('integralTo is the numeric integral of valueAt, held before and after the points', () {
      for (final t in <double>[0, 500, 1000, 3500, 6000, 9000, 12000, 17400]) {
        expect(rate.integralTo(t), closeTo(numeric(t), 0.01), reason: 't=$t');
      }
      expect(rate.integralTo(-5), 0);
      expect(MixEnvelope.empty.integralTo(5000, whenEmpty: 1), 5000);
    });

    test('the position across the mix follows the integral, not a straight line', () {
      const mixMs = 17400;
      final h = NativeHandoff(
        outgoingId: 'a',
        incomingId: 'b',
        takeoverMs: 50000,
        cueMs: 2000,
        resumeMs: 2000 + numeric(mixMs.toDouble()).round(),
        mixMs: mixMs,
        incomingDurationMs: 200000,
        inRate: rate,
      );
      for (final q in <int>[1, 2, 3, 4]) {
        final t = mixMs * q ~/ 4;
        expect(h.incomingPosition(_ms(50000 + t)).inMilliseconds, closeTo(2000 + numeric(t.toDouble()), 1),
            reason: '${q * 25} %');
      }
      expect(h.incomingPosition(_ms(50000 + mixMs + 700)).inMilliseconds, h.resumeMs + 700);
    });
  });

  group('NativeHandoff clock', () {
    test('runs from the cue to the resume point across the mix, then on at normal speed', () {
      expect(_handoff.incomingPosition(_ms(90000)), _ms(0), reason: 'before the takeover: the cue');
      expect(_handoff.incomingPosition(_ms(96750)).inMilliseconds, closeTo(4562, 1));
      expect(_handoff.incomingPosition(_ms(99750)), _ms(9123), reason: 'the splice: the clip starts here');
      expect(_handoff.incomingPosition(_ms(100250)), _ms(9623), reason: 'trailing frames of the outgoing item');
    });

    test('a mix that outlasts the outgoing file keeps one clock through both items', () {
      // The file ends 3 s before the mix does: the player goes to the incoming item (raw 41800 there,
      // the resume point) while 38800 is what is heard, and steps back at the splice.
      const h = NativeHandoff(
        outgoingId: 'a', incomingId: 'b', takeoverMs: 180000, cueMs: 17800, resumeMs: 41800,
        mixMs: 24000, incomingDurationMs: 200000, outgoingDurationMs: 201000,
      );
      expect(h.overhangMs, 3000);
      final view = NativeHandoffView()..begin(h);
      final shown = <int>[];
      void at(int raw, String id) => shown.add(view.position(Duration(milliseconds: raw), id).inMilliseconds);
      for (var t = 199000; t < 201000; t += 200) {
        at(t, 'a');
      }
      for (var t = 41800; t < 45800; t += 200) {
        at(t, 'b'); // the last second of it on the runway, after the mix
      }
      for (var t = 42800; t < 45000; t += 200) {
        at(t, 'b'); // the splice: the player's clock is the song's now
      }
      for (var i = 1; i < shown.length; i++) {
        expect(shown[i] - shown[i - 1], 200, reason: 'reading $i: ${shown[i - 1]} -> ${shown[i]}');
      }
      expect(view.handoff, isNull, reason: 'the correction ends with the splice');
    });

    test('the view drops the handoff once the player leaves the outgoing item', () {
      final view = NativeHandoffView()..begin(_handoff);
      expect(view.position(_ms(99000), 'a'), isNot(_ms(99000)));
      expect(view.position(_ms(99000), null), isNot(_ms(99000)), reason: 'unknown: keep');
      expect(view.position(_ms(9500), 'b'), _ms(9500), reason: 'on the incoming item: the real clock');
      expect(view.handoff, isNull);
      expect(view.position(_ms(99000), 'a'), _ms(99000), reason: 'gone for good');
    });
  });

  group('the provider through a native mix', () {
    late MusicProvider provider;
    String? playerId;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      provider = MusicProvider();
      playerId = 'a';
      provider.debugPlayerWindowId = () => playerId;
      provider.debugSetCurrentTrack(_track('a'));
      provider.debugRegisterWindowed(_track('a'));
      provider.debugRegisterWindowed(_track('b'));
      provider.debugSetDuration(_ms(100000));
      provider.debugSetPlaying(true);
    });

    tearDown(() {
      try {
        provider.dispose();
      } catch (_) {}
    });

    test('counts the outgoing song down normally before the handoff', () {
      provider.debugOnPlayerPosition(_ms(93750));
      provider.debugOnPlayerPosition(_ms(95000));
      expect(provider.currentTrack?.id, 'a');
      expect(provider.position, _ms(95000));
      expect(_remaining(provider.duration, provider.position), '-0:05');
    });

    test('at the handoff the title, times and position are the incoming song\'s, and never -0:00', () async {
      provider.debugOnPlayerPosition(_ms(96750)); // the midpoint
      provider.transitions.nativeHandoff.value = _handoff;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(provider.currentTrack?.id, 'b', reason: 'the title moves on with the sound');
      provider.debugSetPlaying(true); // the idle test player reports paused in the meantime
      expect(provider.duration, _ms(100000));
      expect(provider.position.inMilliseconds, closeTo(4562, 1), reason: 'the incoming song\'s real position');

      // The outgoing item runs on to its end and past it (its trailing frames): the readout is the
      // incoming song's all the while, so it is never parked at -0:00.
      final seen = <String>[];
      for (final raw in [97500, 99750, 100000, 100400, 101000]) {
        provider.debugOnPlayerPosition(_ms(raw));
        seen.add(_remaining(provider.duration, provider.position));
        expect(provider.currentTrack?.id, 'b');
      }
      expect(seen, isNot(contains('-0:00')));
      expect(provider.position.inMilliseconds, greaterThan(9123), reason: 'on from the resume point');

      // The player reaches the clipped incoming item: its own clock (clip offset included) takes over.
      playerId = 'b';
      provider.debugOnPlayerPosition(_ms(9700));
      expect(provider.position, _ms(9700));
      expect(provider.currentTrack?.id, 'b');
    });

    test('the outgoing item naming itself after the handoff does not bring its song back', () async {
      provider.debugOnPlayerPosition(_ms(96750));
      provider.transitions.nativeHandoff.value = _handoff;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentTrack?.id, 'b');

      provider.debugOnWindowItem('a'); // the window was topped up; the player is still on a
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentTrack?.id, 'b', reason: 'the title flipped back until the splice');

      playerId = 'b'; // the splice
      provider.debugOnWindowItem('b');
      provider.debugOnPlayerPosition(_ms(9700));
      expect(provider.currentTrack?.id, 'b');

      provider.debugRegisterWindowed(_track('a'));
      playerId = 'a'; // and from then on going back to a is a real change
      provider.debugOnWindowItem('a');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentTrack?.id, 'a');
    });

    test('a handoff for a song that is not the one playing is ignored', () async {
      provider.debugSetCurrentTrack(_track('z'));
      provider.debugOnPlayerPosition(_ms(96750));
      provider.transitions.nativeHandoff.value = _handoff;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentTrack?.id, 'z');
      expect(provider.position, _ms(96750));
    });
  });

  testWidgets('the scrubber glides to the incoming song\'s position instead of snapping', (tester) async {
    var value = 0.97;
    late StateSetter set;
    final shown = <double>[];
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, setState) {
        set = setState;
        return JumpSmoother(
          value: value,
          builder: (context, smoothed) {
            shown.add(smoothed);
            return const SizedBox();
          },
        );
      }),
    ));
    set(() => value = 0.05); // the handoff: 97 s of 100 -> 5 s
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(shown.last, inExclusiveRange(0.05, 0.97), reason: 'mid-glide, not at either end');
    await tester.pumpAndSettle();
    expect(shown.last, closeTo(0.05, 1e-6));
  });
}
