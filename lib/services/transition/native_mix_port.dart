// lib/services/transition/native_mix_port.dart
//
// What the transition engine needs from AutoMix v2's native mixer (docs/PLAN-automix-v2.md
// section 3.5), as an interface of its own: the engine's existing TransitionDecks and
// TransitionHooks stay exactly as they were (the legacy two-deck path, and every test written
// against it), and the native path is one more, optional collaborator.
//
// The flag. The native path is OFF unless the app is built with
//
//   flutter run --dart-define=AUTOMIX_NATIVE=true
//
// A dart-define and not a setting: it is a developer switch for the device runs of spikes S1-S4
// (PLAN section 4), it changes nothing visible, and an app built without it cannot reach the
// native path at all. The orchestrator flips the default after measuring.

import 'native_mixer.dart';
import 'mix_plan.dart';

/// Whether this build routes transitions through the native mixer when it can.
const bool kAutomixNative = bool.fromEnvironment('AUTOMIX_NATIVE');

/// Whether this build turns the native PCM dump on at startup (`--dart-define=AUTOMIX_DUMP=true`): the
/// PCM each sink receives goes to `<cache>/mixdump`, the rendered mixes to `<cache>/mixdump/render`.
/// No UI, off by default; it is for the device runs that analyse a mix.
const bool kAutomixDump = bool.fromEnvironment('AUTOMIX_DUMP');

abstract class NativeMixPort {
  /// The native path is switched on, and the platform and the sink are there for it.
  bool get enabled;

  /// The playing deck's audio session id (the sink registers under it), null before playback.
  int? get sessionId;

  /// A local or cached file of [trackId], or null when the song is only available as a stream
  /// (plan risk R11: such a pair uses the legacy engine).
  Future<String?> incomingFile(String trackId);

  /// Makes [trackId]'s file exist now (a streamed song is downloaded through the audio proxy
  /// instead of waiting for the player to prepare it) and completes with its path once it is
  /// whole, or null when it could not be (metered or offline, a hot phone, a failed download).
  /// Called once per pair, well before the arm.
  Future<String?> prefetchIncoming(String trackId);

  /// Why the last [arm] returned null (the native side's reason code), for the decision log.
  String? get lastArmFailure => null;

  /// Arms [plan] on the sink; null when anything refused.
  Future<NativeArmResult?> arm(MixPlan plan, {required int sessionId, required String inFile});

  /// Abandons the armed or running mix.
  Future<void> abort({required int sessionId, String reason = 'abort'});

  /// What the sink did with the armed mix.
  Stream<NativeMixEvent> get events;

  /// Replaces the player's next item (which must be [nextId]) with [file] clipped to start at
  /// [start]. False when the window is not as expected.
  Future<bool> clipNext({required String nextId, required String file, required Duration start});

  /// Puts the original next item back (a no-op when nothing was clipped, or the clipped item is
  /// already playing).
  Future<void> restoreNext();
}
