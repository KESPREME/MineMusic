import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'transition_engine_test.dart' show FakeDecks, FakeHooks;

/// WHEN THE ENGINE ASKS FOR THE ANALYSIS OF THE NEXT SONG.
///
/// A new song starts with the busiest frames of the whole session: the backdrop
/// cross-fade, the hero swap, the player opening. Measuring the next song (a
/// stream lookup, a download, a decode) is a job nothing is waiting for, so it
/// waits until the song has been playing for ten seconds. It never waits so
/// long that a mix could miss it: a short song asks at once.

class _Hooks extends FakeHooks {
  _Hooks(super.decks);

  final List<String> requested = <String>[];

  @override
  void requestAnalysis(String trackId) => requested.add(trackId);
}

class _Rig {
  _Rig._(this.tester, this.decks, this.hooks, this.settings, this.engine);

  final WidgetTester tester;
  final FakeDecks decks;
  final _Hooks hooks;
  final TransitionSettings settings;
  final TransitionEngine engine;

  /// Runs [body] against a fresh rig, then disposes the engine: a widget test
  /// fails on a timer still pending when its body returns.
  static Future<void> run(
    WidgetTester tester,
    Future<void> Function(_Rig r) body, {
    int durationMs = 200000,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    final decks = FakeDecks(durationMs: durationMs);
    final hooks = _Hooks(decks);
    final engine = TransitionEngine(decks: decks, hooks: hooks, settings: settings);
    final rig = _Rig._(tester, decks, hooks, settings, engine);
    try {
      await body(rig);
    } finally {
      rig.close();
    }
  }

  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    engine.dispose();
    settings.dispose();
  }

  /// Plays for [ms]: the song's position moves and the engine's timers run.
  Future<void> play(int ms) async {
    for (var left = ms; left > 0; left -= 250) {
      final step = left < 250 ? left : 250;
      decks.advance(step);
      await tester.pump(Duration(milliseconds: step));
    }
  }

  /// Time passes with the song paused: the position does not move.
  Future<void> idle(int ms) => tester.pump(Duration(milliseconds: ms));
}

void main() {
  testWidgets('asks for neither song in the first ten seconds, then for both',
      (tester) async {
    await _Rig.run(tester, (r) async {
      r.engine.poke();

      await r.play(9500);
      expect(r.hooks.requested, isEmpty);

      await r.play(1000);
      expect(r.hooks.requested, <String>['a', 'b']);
    });
  });

  testWidgets('a new song starts its own ten seconds, and the old wait is dropped',
      (tester) async {
    await _Rig.run(tester, (r) async {
      r.engine.poke();
      await r.play(4000);

      // The listener skips: song b is now playing from the start, c is next.
      r.decks.activePos = 0;
      r.decks.current = 'b';
      r.hooks.ctx = const TransitionContext(currentId: 'b', nextId: 'c');
      r.engine.poke();

      await r.play(9000); // 13 s after the first song began
      expect(r.hooks.requested, isEmpty, reason: 'the first wait ended with song a');

      await r.play(1500);
      expect(r.hooks.requested, <String>['b', 'c']);
    });
  });

  testWidgets('a song that is already past ten seconds is asked for at once',
      (tester) async {
    await _Rig.run(tester, (r) async {
      r.decks.activePos = 15000;
      r.engine.poke();
      await r.play(500);
      expect(r.hooks.requested, <String>['a', 'b']);
    });
  });

  testWidgets('a song too short to wait is asked for at once', (tester) async {
    await _Rig.run(tester, durationMs: 60000, (r) async {
      r.engine.poke();
      await r.play(500);
      expect(r.hooks.requested, <String>['a', 'b']);
    });
  });

  testWidgets('the wait stops while the song is paused and resumes from where it was',
      (tester) async {
    await _Rig.run(tester, (r) async {
      r.engine.poke();
      await r.play(3000);

      r.decks.activePlay = false;
      r.engine.poke();
      await r.idle(30000);
      expect(r.hooks.requested, isEmpty, reason: 'paused: no clock runs');

      r.decks.activePlay = true;
      r.engine.poke();
      await r.play(6500);
      expect(r.hooks.requested, isEmpty, reason: '9.5 s into the song');
      await r.play(1000);
      expect(r.hooks.requested, <String>['a', 'b']);
    });
  });

  testWidgets('a disposed engine asks for nothing', (tester) async {
    await _Rig.run(tester, (r) async {
      r.engine.poke();
      await r.play(3000);
      r.close();
      await r.idle(30000);
      expect(r.hooks.requested, isEmpty);
    });
  });

  test('stepped by hand: nothing at the start of a song, both once ten seconds in',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    final decks = FakeDecks(durationMs: 200000);
    final hooks = _Hooks(decks);
    final engine = TransitionEngine(
        decks: decks, hooks: hooks, settings: settings, autoSchedule: false);
    addTearDown(() {
      engine.dispose();
      settings.dispose();
    });

    engine.tick();
    expect(hooks.requested, isEmpty);

    decks.activePos = 10000;
    engine.tick();
    expect(hooks.requested, <String>['a', 'b']);
  });
}
