// What a listener does during a mix, and in the second after it: the position,
// the seek bar and the words must agree afterwards.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mix_clock_replay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<MixReplay> started([ReplayMix mix = const ReplayMix()]) async {
    final r = MixReplay(mix);
    await r.start();
    addTearDown(r.dispose);
    return r;
  }

  /// Runs to the handoff and [ms] beyond it: the player on the outgoing item.
  Future<MixReplay> mixing([int ms = 500]) async {
    final r = await started();
    await r.run(2000 + ms);
    expect(r.onIncoming, isFalse);
    return r;
  }

  /// Runs to the item change and [ms] beyond it: the splice still to come.
  Future<MixReplay> changedItem([int ms = 300, ReplayMix mix = const ReplayMix()]) async {
    final r = await started(mix);
    while (!r.onIncoming) {
      await r.run(8);
    }
    await r.run(ms);
    expect(r.spliced, isFalse);
    return r;
  }

  /// Everything agrees with the song. [slack] is how old the last reading the
  /// app holds may be.
  void agrees(MixReplay r, {int slack = 220}) {
    expect(r.clock.positionMs, closeTo(r.truth, 40), reason: 'words');
    expect(r.bar, closeTo(r.truth, slack), reason: 'seek bar');
    expect(r.provider.position.inMilliseconds, closeTo(r.truth, slack), reason: 'position');
  }

  final moments = <String, Future<MixReplay> Function()>{
    'during the mix': () => mixing(),
    'before the splice': () => changedItem(),
  };

  moments.forEach((when, at) {
    test('a seek (a tapped line, a finished scrub) $when', () async {
      final r = await at();
      await r.seek(60000);
      await r.run(600);
      agrees(r);
      await r.run(3000);
      agrees(r);
      expect(r.clock.rate, closeTo(1.0, 0.01));
    });

    test('a pause $when, and on again', () async {
      final r = await at();
      await r.pause();
      await r.run(3000);
      agrees(r, slack: 40);
      await r.resume();
      await r.run(3000);
      agrees(r);
    });

    test('the lyrics opened while paused $when', () async {
      final r = await at();
      await r.pause();
      await r.run(1000);
      r.reopenLyrics();
      await r.run(200);
      agrees(r, slack: 40);
    });

    test('the lyrics opened $when', () async {
      final r = await at();
      r.reopenLyrics();
      await r.run(600);
      agrees(r);
      await r.run(3000);
      agrees(r);
      expect(r.clock.rate, closeTo(1.0, 0.01));
    });

    test('the app to the background $when, and back', () async {
      final r = await at();
      r.feed.didChangeAppLifecycleState(AppLifecycleState.paused);
      await r.run(5000);
      // (Stale by up to a reading, as the app's position is on the way back.)
      r.feed.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await r.run(600);
      agrees(r);
      await r.run(3000);
      agrees(r);
      expect(r.clock.rate, closeTo(1.0, 0.01));
    });
  });

  test('the player is stepped while paused: the app hears of it', () async {
    // (The outgoing length unknown: nothing has held the reading on the song.)
    final r = await changedItem(300, const ReplayMix(knownDuration: false));
    await r.pause();
    // The splice had gone through just before the pause; PositionClock finds it a
    // tick later.
    r.spliceNow();
    await r.report();
    await r.run(100);
    agrees(r, slack: 40);
    r.reopenLyrics();
    await r.run(200);
    agrees(r, slack: 40);
  });

  test('"next" as the mix hands over lands on the new song, and the app with it', () async {
    final r = await mixing(100);
    await r.skipAsItHandsOver();
    await r.run(600);
    expect(r.provider.currentTrack?.id, r.b.id);
    agrees(r);
  });

  test('"next" as the mix hands over, while paused', () async {
    final r = await mixing(100);
    await r.pause();
    await r.skipAsItHandsOver();
    await r.run(100);
    expect(r.provider.currentTrack?.id, r.b.id);
    agrees(r, slack: 40);
  });
}
