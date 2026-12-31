// lib/services/transition/native_mix_port.dart
//
// What the transition engine needs from AutoMix v2's native mixer (docs/PLAN-automix-v2.md
// section 3.5), as an interface of its own: the engine's existing TransitionDecks and
// TransitionHooks stay exactly as they were (the legacy two-deck path, and every test written
// against it), and the native path is one more, optional collaborator.
//
// The flag. The native path is ON in every release and profile build, however it was built: a
// release must not depend on someone remembering a build argument. Debug builds and tests keep it
// off unless they ask:
//
//   flutter run --dart-define=AUTOMIX_NATIVE=true
//
// `--dart-define=AUTOMIX_NATIVE=false` takes it out of any build.

import 'package:flutter/foundation.dart' show immutable;

import 'native_mixer.dart';
import 'mix_plan.dart';

/// Whether this build routes transitions through the native mixer when it can.
const bool kAutomixNative = bool.fromEnvironment(
  'AUTOMIX_NATIVE',
  defaultValue: bool.fromEnvironment('dart.vm.product') || bool.fromEnvironment('dart.vm.profile'),
);

/// Whether this build turns the native PCM dump on at startup (`--dart-define=AUTOMIX_DUMP=true`): the
/// PCM each sink receives goes to `<cache>/mixdump`, the rendered mixes to `<cache>/mixdump/render`.
/// No UI, off by default; it is for the device runs that analyse a mix.
const bool kAutomixDump = bool.fromEnvironment('AUTOMIX_DUMP');

/// How [NativeMixPort.prefetchIncoming] ended: the file when it is whole, and why (or why not):
/// `cached`, `done`, `unregistered`, `failed`, `timeout`, `no_proxy`, `no_track`, `offline`,
/// `low_data`, `network`, `thermal`, `error`. [fetch] says what the download did (null when nothing
/// was fetched: a file that was already there).
@immutable
class NativePrefetch {
  const NativePrefetch(this.file, this.why, {this.fetch});

  final String? file;
  final String why;
  final NativeFetch? fetch;
}

/// What a fetch of the incoming song did, as the AUTOMIX lines print it:
/// `fetch=head|full|cached bytes= kbps= ttfbMs= ranged=y|n chunks=`. [coverMs] is how much of the song a head file covers (the whole
/// song for a full one), the number a mix's region is checked against.
@immutable
class NativeFetch {
  const NativeFetch({
    required this.kind,
    this.bytes = 0,
    this.ms = 0,
    this.ttfbMs = -1,
    this.ranged = false,
    this.chunks = 0,
    this.coverMs = 0,
  });

  /// `head`, `full` or `cached`.
  final String kind;
  final int bytes;

  /// Wall time of the fetch, ms.
  final int ms;
  final int ttfbMs;
  final bool ranged;
  final int chunks;
  final int coverMs;

  bool get isHead => kind == 'head';
  int get kbps => ms <= 0 ? 0 : (bytes * 8 / ms).round();

  String get tag => 'fetch=$kind bytes=$bytes kbps=$kbps ttfbMs=$ttfbMs '
      'ranged=${ranged ? 'y' : 'n'} chunks=$chunks';
}

/// How much of the incoming song the head fetch asks for: the mix's region ends at the cue plus the
/// overlap (stretched) plus a margin. The longest plan the planner makes is a
/// Long mix: MixPlanner.headBudgetMs (63 s) of cue, overlap and what plays on after it, with the
/// region slack and the head margin (test/native_head_budget_test.dart). A longer plan is
/// refused as `b_short`, early. About 1.1 MB at 136 kbps Opus.
const int kHeadMs = 65000;

/// What a native mix port can do beyond the whole-file path: fetch only the incoming song's HEAD, and
/// continue the window's next item from the song's stream. Optional (a port without it is the whole-file
/// port it always was): the engine asks `native is NativeHeadPort`.
abstract class NativeHeadPort {
  /// The first [wantMs] of [trackId] as a file of its own, with Range requests. [NativePrefetch.file] is that
  /// head file (or the song's complete file when it is already on the device); null with a `why` when the
  /// song cannot be fetched that way (`no_range`: the host ignores Range, `offline`, `thermal`, ...). The caller
  /// then fetches the whole file.
  Future<NativePrefetch> prefetchHead(String trackId, {required int wantMs, Duration? timeout});

  /// [NativeMixPort.arm] for a head file: a region that runs past the file's end is refused as `b_short`
  /// ([NativeMixPort.lastArmFailure]) instead of being mixed with silence.
  Future<NativeArmResult?> armFromHead(MixPlan plan, {required int sessionId, required String headFile});

  /// [NativeMixPort.clipNext] for a mix rendered from a head file: the clipped item plays the song's own
  /// stream from [start], not the (short) head file.
  Future<bool> clipNextFromStream({required String nextId, required Duration start});
}

abstract class NativeMixPort {
  /// The native path is switched on, and the platform and the sink are there for it.
  bool get enabled;

  /// The playing deck's audio session id (the sink registers under it), null before playback.
  int? get sessionId;

  /// A local or cached file of [trackId], or null when the song is only available as a stream
  /// (plan risk R11: such a pair uses the legacy engine).
  Future<String?> incomingFile(String trackId);

  /// Makes [trackId]'s file exist now (a streamed song is downloaded through the audio proxy
  /// instead of waiting for the player to prepare it) and completes once it is whole or it will
  /// not be: [NativePrefetch.file] is its path, null when it could not be (metered or offline, a hot
  /// phone, a failed or too slow download), [NativePrefetch.why] says which. [timeout] is how long
  /// it may take; the download itself goes on after that. Called once per pair, well before the arm.
  Future<NativePrefetch> prefetchIncoming(String trackId, {Duration? timeout});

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
