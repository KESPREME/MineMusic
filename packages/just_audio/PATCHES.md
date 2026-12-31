# Vendored just_audio 0.10.5

Source: https://pub.dev/packages/just_audio/versions/0.10.5 (MIT, see `LICENSE`),
copied from the pub cache. Wired in through `dependency_overrides` in the root
`pubspec.yaml`. Dropped from the copy: `example/`, `test/` (not part of the
plugin build). Gradle/CMake output under `android/` is git-ignored.

Why vendored: AutoMix v2 needs to wrap the ExoPlayer audio sink
(`docs/PLAN-automix-v2.md` section 3). just_audio builds its player with
`new DefaultRenderersFactory(context)` and offers no hook for an `AudioSink`.
Commit `50bb6b3` is the pub release unchanged; everything below came after it.

## Edits to upstream files (budget: 40 lines; used: 40 = 38 added, 2 removed)

| File | Lines | Change |
|---|---|---|
| `android/src/main/java/com/ryanheise/just_audio/AudioPlayer.java` | +2 imports, 1 changed (`:780`), +2 in the `clipping` case (+5 / -1) | `new DefaultRenderersFactory(context)` becomes `new MixRenderersFactory(context)`; while AutoMix mode is on, `ClippingMediaSource` is built with `enableInitialDiscontinuity=false` (see the last section) |
| `android/build.gradle` | +33 / -1 | `ndkVersion "28.2.13676358"`; `minSdk` 16 -> 21 (NDK r26+ cannot target lower; the app's minSdk is 24); `consumerProguardFiles "consumer-rules.pro"`; `externalNativeBuild.cmake` (abiFilters: arm64-v8a, armeabi-v7a, x86_64, narrowed to what `-Ptarget-platform` asks for so an arm64 release builds one ABI; `-DANDROID_STL=c++_static`; path `src/main/cpp/CMakeLists.txt`, CMake 3.22.1); `testOptions.unitTests.returnDefaultValues`; `testImplementation junit:junit:4.13.2` |

Nothing else upstream was touched (`JustAudioPlugin.java`, `MainMethodCallHandler.java`,
`lib/just_audio.dart` are as released).

## Additions (new files)

- `android/src/main/java/com/ryanheise/just_audio/mix/`
  - `MixRenderersFactory`: `DefaultRenderersFactory` whose `buildAudioSink` returns
    `MixAudioSink(super.buildAudioSink(...), <cache>/mixdump)`.
  - `MixAudioSink`: `ForwardingAudioSink`. PASS = pure forwarder. Differences, all off
    by default: in AutoMix mode `getFormatOffloadSupport` answers unsupported and
    `setOffloadMode` forces `OFFLOAD_MODE_DISABLED` (effective from the next
    configuration); registers in `MixControl` by audio session id; optional PCM dump.
  - `MixControl`: process-wide AutoMix/dump flags and the session-id -> sink registry.
    `MixControl.isMixBusy()` (AM3): true while any sink has a mix armed or running, or `MixChannel.arm`
    is decoding/opening one. The app's beat analysis (`BeatAnalysis.java`) checks it before it starts and
    between its steps, so the network never runs beside a render.
  - `PcmDump`: debug dump of what the sink accepted (see below).
  - `MixNative`: guarded `System.loadLibrary("minemix")`, `version()`, `selfTest()`, the renderer over
    direct `ByteBuffer`s (one-shot `render(planJson, a, b, out, info)`, streaming `open` / `process` /
    `stats` / `close`, errors as negative codes plus `lastError()`) and, since P1c, the streaming
    polyphase sample-rate converter (`resamplerOpen` / `Process` / `Flush` / `Close`).
  - P1c (the native mix, behind AutoMix mode and the app's `AUTOMIX_NATIVE` flag):
    - `MixAudioSink` is no longer only a forwarder once AutoMix mode is on and a configuration is
      16-bit or float stereo PCM: it runs the float pipeline at the device rate (conversion, 87-frame
      FIFO) and the state machine PASS -> ARMED -> RENDER -> (TAIL | DROP) -> COLLECT -> PASS. Its class
      comment has the diagram and the rules; `MixPipelineTest` pins them (takeover frame, FIFO delay,
      backpressure, lag recovery to the sample, splice click statistic, abort ramp, flush).
    - `MixChannel.arm` decodes the incoming region (`RegionDecoder`: MediaExtractor + MediaCodec,
      `RegionAssembler` does the cue cut and the stereo/rate conversion), opens the native renderer and
      hands it to the sink (`MixArm`); `MixControl.arm` / `abort` find the sink by audio session id.
    - `MixEvent`: started / handoff / done / aborted(reason), delivered to the app's `MixerChannel`.
    - `MixSplice`: the lag search (normalized cross-correlation, +-960 lags at 48 kHz) and the crossfade.
    - `RateConverter`, `MixRenderer`: the two seams (native in production, fakes in the JVM tests).
- `android/src/main/cpp/`: `mix_plan.{h,cpp}` (the MixPlan, its JSON reader and validation, the
  twin of `lib/services/transition/mix_plan.dart`), `mix_renderer.{h,cpp}` (the renderer: sample
  envelopes, Signalsmith stretch, 200 Hz low shelves, true-peak lookahead limiter; its contract is
  in the header), `CMakeLists.txt` (Android), `minemix_core.cmake` (shared
  with `tool/mix_render`), `minemix.{h,cpp}` (portable core), `jni.cpp`,
  `third_party/` (see `third_party/VENDORED.md`).
- `android/consumer-rules.pro`: keeps `MixNative`'s JNI method names under R8.
- `android/src/test/.../MixAudioSinkTest.java`: 12 JVM tests. Run:
  `cd android && gradlew :just_audio:testDebugUnitTest` (they forward every
  `AudioSink` method, gate offload only in AutoMix mode, register/unregister by session
  id, and cover the dump including its cap).

The app side (`android/app/.../MixerChannel.java`, registered in `MainActivity`,
channel `mine_music/mixer`) lives outside this package; Dart wrapper:
`lib/services/transition/native_mixer.dart`.

## PCM dump (spikes S1/S2)

`mine_music/mixer` `setDump(true)` -> for every stream configuration a sink sees:
`<cache>/mixdump/<audioSessionId>-<n>.pcm` (bytes exactly as the sink received them,
little-endian, in the sink's input encoding) and `<audioSessionId>-<n>.json` (format,
cap, `events` for flush/discontinuity with their byte offset, `runs` =
`[ptsUs of the buffer, byte offset in the .pcm, byte count, byte offset inside that
buffer]` for every accepted run). A file stops at 60 s of audio, at most 4 files per
switch-on, at most 16 files kept in the directory. While a mix runs it also writes what
the sink handed the delegate for that mix (after rendering and splice) to
`<cache>/mixdump/render/`, same file format, one file per mix; the mix's log line is
tagged `MixSink` (plan type, takeover frame, resume lag found, deepest limiter gain,
underruns). Off by default; nothing is written in release unless the channel turns it on. Pull with
`adb exec-out run-as com.example.music_streaming_app cat cache/mixdump/<file>` (debug
builds).

## `ClippingMediaSource(..., enableInitialDiscontinuity=false, ...)`: applied in P1c, only in AutoMix mode

The plan (section 3.2) wants the 6-argument constructor at `AudioPlayer.java:670`
so that A -> `ClippingAudioSource(B, start != 0)` is gapless. Read from the Media3
1.4.1 sources:

- `ClippingMediaPeriod.selectTracks` keeps the initial discontinuity only if the
  clip start is not 0 **and** `MimeTypes.allSamplesAreSyncSamples(mime, codecs)` is
  false for a selected track (`shouldKeepInitialDiscontinuity`). That whitelist holds
  MP3, FLAC, raw PCM, A-law/mu-law, AC-3/E-AC-3 and AAC with a parseable `mp4a`
  object type other than xHE-AAC. So for those the stock constructor already drops
  the discontinuity: the patch changes nothing.
- It is kept for **Opus, Vorbis**, AAC with no/unparseable codec string and xHE-AAC.
  There `ExoPlayerImplInternal.maybeUpdateReadingPeriod` sees the pending
  discontinuity, plays all renderer data out, then disables and re-enables the
  renderers: a flush and a gap at the A -> B boundary, not a gapless handover.
- Why Media3 keeps it for those codecs (comment in `shouldKeepInitialDiscontinuity`):
  the clipping stream shifts timestamps by the clip start, and the first buffer after
  a seek can start before it (negative timestamps, as an Opus/Vorbis seek pre-roll
  would produce), which a renderer "may not allow". The sources do not show this is
  harmless for audio-only items with pre-roll, so "safe for audio" is not established
  from reading them.

Decision at P1a: leave it. **P1c applies it** (2 lines at the `clipping` case of
`AudioPlayer.getAudioSource`: `if (MixControl.isAutoMixMode()) return new ClippingMediaSource(child,
start, end, false, false, false)`), because the native mix needs exactly this boundary: the player's
next item is `ClippingAudioSource(B, start: resumeMs)` and, for Opus and Vorbis, the stock constructor
would turn the A -> B hand-over into a renderer disable/enable (a flush and a gap). With AutoMix mode off
the stock constructor is used, so nothing changes. **Spike S2 is still the proof** that the dumped PCM
across that boundary equals the reference concatenation for AAC -> AAC, AAC -> Opus, Opus -> AAC, MP3 ->
AAC and FLAC -> AAC; if it does not, the patch is the first thing to look at.