// The lyrics across the two-deck engine's mix: the incoming song is stretched to
// the beat, the decks trade roles halfway, and the tempo walks back afterwards.

import 'package:flutter_test/flutter_test.dart';

import 'support/mix_clock_replay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<DeckReplay> played(DeckReplay r) async {
    await r.start();
    addTearDown(r.dispose);
    await r.run(DeckReplay.settledMs + 5000);
    expect(r.provider.currentTrack?.id, r.b.id);
    return r;
  }

  for (final rate in <double>[1.04, 0.96, 1.08]) {
    // 300 ms: a song downloading while the mix runs notifies that often.
    for (final notify in <int?>[null, 700, 300]) {
      final label = 'at $rate${notify == null ? '' : ', the provider notifying'}';
      test('$label: on the song at the hand-over, through the overlap and back at 1.0', () async {
        final r = await played(DeckReplay(rate: rate, notifyEveryMs: notify));
        expect(r.worst(from: DeckReplay.handoverMs + 100), lessThanOrEqualTo(40));
        expect(r.backwards(from: DeckReplay.handoverMs + 600), 0);
        expect(r.clock.rate, closeTo(1.0, 0.01));
      });
    }
  }

  test('a stale position at the track change is not learned as tempo', () async {
    final r = await played(DeckReplay(staleMs: 200));
    expect(r.worst(from: DeckReplay.handoverMs + 600), lessThanOrEqualTo(40));
    expect(r.backwards(from: DeckReplay.handoverMs + 600), 0);
  });
}
