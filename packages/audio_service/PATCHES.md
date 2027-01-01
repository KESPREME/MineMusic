# Vendored audio_service 0.18.18

Source: https://pub.dev/packages/audio_service/versions/0.18.18 (MIT, see `LICENSE`),
copied from the pub cache without `example/` and `test/`. Wired in through
`dependency_overrides` in the root `pubspec.yaml`.

Why vendored: the media browser service is exported for Android Auto, and upstream
answers every app that connects. The package has no hook for the caller, and only
the service itself can see who is asking.

| File | Change |
|---|---|
| `android/.../AudioService.java` | `onGetRoot` refuses anyone `BrowserCallers` does not trust; `callerTrusted()` asks again in `onLoadChildren`, `onLoadItem` and `onSearch` (Android 9 and later, where the caller is known there) |
| `android/.../BrowserCallers.java` | new: this app, apps signed with its key, apps that come with the phone, and Android Auto by its certificate |
