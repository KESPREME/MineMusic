# Vendored just_audio 0.10.5

Source: https://pub.dev/packages/just_audio/versions/0.10.5 (MIT, see `LICENSE`),
copied from the pub cache. Wired in through `dependency_overrides` in the root
`pubspec.yaml`. Dropped from the copy: `example/`, `test/` (not part of the
plugin build), and Gradle build output that the pub cache carried.

Why vendored: AutoMix v2 needs to wrap the ExoPlayer audio sink
(`docs/PLAN-automix-v2.md` section 3). just_audio builds its player with
`new DefaultRenderersFactory(context)` and offers no hook for an `AudioSink`.

## Patches against 0.10.5

None yet. The first commit of this directory is byte-for-byte the pub release.
