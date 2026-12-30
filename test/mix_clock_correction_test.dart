// The lyrics after an AutoMix: the player's clock steps at the splice (the
// Android side now says so, see PositionClock), and the words must neither lag
// behind the song nor lurch.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/native_handoff.dart';

import 'support/mix_clock_replay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<MixReplay> played(ReplayMix mix, {int forMs = 12000}) async {
    final r = MixReplay(mix);
    await r.start();
    addTearDown(r.dispose);
    await r.run(forMs);
    expect(r.spliced, isTrue, reason: 'the run reaches the splice');
    return r;
  }

  /// The words have settled on the song this long after the handoff.
  const int settled = 3000;

  test('a splice that steps +300 ms: the words stay on the song right through it', () async {
    final r = await played(const ReplayMix(trailingMs: 300));
    expect(r.worst(from: settled), lessThanOrEqualTo(40));
    expect(r.backwards(from: settled), 0);
    expect(r.provider.position.inMilliseconds, closeTo(r.truth, 220));
    expect(r.clock.rate, closeTo(1.0, 0.01));
  });

  test('a long file tail (+1100 ms) is carried the same way', () async {
    final r = await played(const ReplayMix(trailingMs: 1100));
    expect(r.worst(from: settled), lessThanOrEqualTo(40));
    expect(r.backwards(from: settled), 0);
  });

  test('a mix that outlasts the outgoing file by 3 s: the step back is not seen', () async {
    final r = await played(const ReplayMix(trailingMs: -3000), forMs: 14000);
    expect(r.worst(from: settled), lessThanOrEqualTo(40));
    expect(r.backwards(from: settled), 0);
  });

  test('an overhang as small as the gap between readings does not stick to the correction', () async {
    final r = await played(const ReplayMix(trailingMs: -250), forMs: 14000);
    expect(r.worst(from: settled), lessThanOrEqualTo(40));
    // Long after: the view has let go and the reading passes as it is.
    expect(r.provider.position.inMilliseconds, closeTo(r.raw, 220));
    expect(r.backwards(from: settled), 0);
  });

  test('when the outgoing length was unknown, the step is announced and the words follow at once', () async {
    final r = await played(const ReplayMix(trailingMs: 300, knownDuration: false));
    final spliced = r.splicedNow!;
    expect(r.worst(from: spliced + 600), lessThanOrEqualTo(40));
    expect(r.announced, isNotEmpty);
    expect(r.clock.rate, closeTo(1.0, 0.01), reason: 'the step is not a change of tempo');
    expect(r.backwards(from: settled), 0);
  });

  test('a step the outgoing length did not predict is announced too', () async {
    final r = await played(const ReplayMix(trailingMs: 300, durationErrorMs: 300));
    final spliced = r.splicedNow!;
    expect(r.worst(from: spliced + 600), lessThanOrEqualTo(40));
    expect(r.clock.rate, closeTo(1.0, 0.01));
  });

  test('a backwards step nothing predicted rolls the words back within the glide', () async {
    final r = await played(const ReplayMix(trailingMs: -700, knownDuration: false), forMs: 14000);
    final spliced = r.splicedNow!;
    expect(r.announced, isNotEmpty);
    expect(r.worst(from: spliced + 600), lessThanOrEqualTo(40));
    expect(r.backwards(from: spliced + 600), 0);
    expect(r.clock.rate, closeTo(1.0, 0.01));
  });

  test('a mix that bent the incoming tempo leaves no wrong rate behind', () async {
    final r = await played(const ReplayMix(trailingMs: 300, inRate: 1.06), forMs: 14000);
    final spliced = r.splicedNow!;
    expect(r.worst(from: spliced + 600), lessThanOrEqualTo(40));
    expect(r.clock.rate, closeTo(1.0, 0.01));
  });

  group('NativeHandoffView around the splice of an overhang mix', () {
    // The file ends 250 ms before the mix does: on the incoming item the player
    // runs that far ahead of the sound, and steps back at the splice.
    const h = NativeHandoff(
      outgoingId: 'a',
      incomingId: 'b',
      takeoverMs: 200000,
      cueMs: 0,
      resumeMs: 6000,
      mixMs: 6000,
      incomingDurationMs: 180000,
      outgoingDurationMs: 205750,
    );
    Duration ms(int v) => Duration(milliseconds: v);

    late int now;
    late List<int> corrections;
    late NativeHandoffView view;
    setUp(() {
      now = 0;
      corrections = <int>[];
      view = NativeHandoffView(nowMs: () => now, onCorrection: (p) => corrections.add(p.inMilliseconds))
        ..begin(h);
    });

    int read(int raw, String id, {int after = 200}) {
      now += after;
      return view.position(ms(raw), id).inMilliseconds;
    }

    test('it lets go at the step, and does not take the correction up again', () {
      expect(read(205600, 'a'), 5600);
      expect(read(6050, 'b'), 5800);
      expect(read(6250, 'b'), 6000);
      // The splice: the player's clock is the song's now.
      expect(read(6200, 'b'), 6200);
      expect(view.handoff, isNull);
      expect(read(6400, 'b'), 6400);
      expect(corrections, isEmpty, reason: 'the words never left the song');
      // Even a reading that looks like the old offset is passed as it is.
      expect(read(6850, 'b'), 6850);
    });

    test('a splice nobody saw is given up after two seconds of song', () {
      expect(read(205600, 'a'), 5600);
      var raw = 6050;
      var shown = 0;
      for (var i = 0; i < 20; i++, raw += 200) {
        shown = read(raw, 'b');
      }
      expect(view.handoff, isNull);
      expect(shown, raw - 200);
      expect(corrections, hasLength(1), reason: 'and the move to the reading is told, once');
    });

    test('every listener asking about one reading gets one answer', () {
      read(205600, 'a');
      final first = read(6050, 'b');
      expect(read(6050, 'b', after: 1), first);
      expect(read(6050, 'b', after: 1), first);
      expect(corrections, isEmpty);
    });

    test('a pause under the hold does not end it', () {
      read(205600, 'a');
      expect(read(6050, 'b'), 5800);
      expect(view.position(ms(6050), 'b', playing: false).inMilliseconds, 5800);
      expect(read(6250, 'b', after: 30000), 6000);
    });
  });
}
