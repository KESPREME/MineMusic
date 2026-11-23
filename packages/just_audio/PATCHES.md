# Vendored just_audio 0.10.5

Source: https://pub.dev/packages/just_audio/versions/0.10.5 (MIT, see `LICENSE`),
copied from the pub cache. Wired in through `dependency_overrides` in the root
`pubspec.yaml`. Dropped from the copy: `example/`, `test/` (not part of the
plugin build). Gradle/CMake output under `android/` is git-ignored.

Why vendored: AutoMix v2 needs to wrap the ExoPlayer audio sink
(`docs/PLAN-automix-v2.md` section 3). just_audio builds its player with
`new DefaultRenderersFactory(context)` and offers no hook for an `AudioSink`.
Commit `50bb6b3` is the pub release unchanged; everything below came after it.

## Edits to upstream files (budget: 40 lines; used: 37 = 35 added, 2 removed)

| File | Lines | Change |
|---|---|---|
| `android/src/main/java/com/ryanheise/just_audio/AudioPlayer.java` | +1 import, 1 changed (`:780`) (+2 / -1) | `new DefaultRenderersFactory(context)` becomes `new MixRenderersFactory(context)` |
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
  - `PcmDump`: debug dump of what the sink accepted (see below).
  - `MixNative`: guarded `System.loadLibrary("minemix")`, `version()`, `selfTest()`, and (P1b,
    compile-only until P1c wires the sink) the renderer over direct `ByteBuffer`s: one-shot
    `render(planJson, a, b, out, info)` and streaming `open` / `process` / `close`, errors as
    negative codes plus `lastError()`.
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
switch-on, at most 16 files kept in the directory. Off by default; nothing is written
in release unless the channel turns it on. Pull with
`adb exec-out run-as com.example.music_streaming_app cat cache/mixdump/<file>` (debug
builds).

## Deliberately NOT applied: `ClippingMediaSource(..., enableInitialDiscontinuity=false, ...)`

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

Decision: leave it. The patch is 3 lines and will be applied in P1b behind
`MixControl.isAutoMixMode()` (so AutoMix-off playback stays byte-identical), once
spike S2 (docs/PLAN-automix-v2.md section 4) has run an Opus -> AAC, AAC -> Opus,
MP3 -> AAC and FLAC -> AAC pair on a device and shown the dumped PCM equals the
reference concatenation. Downloads are "usually m4a/opus"
(`lib/services/downloads/download_manager.dart`), so the app does play Opus and S2
must include it.
