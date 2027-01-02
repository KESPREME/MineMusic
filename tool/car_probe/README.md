# Android Auto service check

This client is a standalone Android APK. It connects from a different UID and never opens Mine Music's activity. Use a disposable x86_64 emulator named `emulator-5554` with a fresh debug install and no account. Keep exclusive use of the emulator throughout.

Run from the repository root in PowerShell with Java, Python, Android SDK 36 and Flutter available.

```powershell
flutter build apk --debug --target-platform android-x64
adb -s emulator-5554 install build/app/outputs/flutter-apk/app-standard-debug.apk
./tool/car_probe/build.ps1
python tool/car_probe/fixture.py
./tool/car_probe/run.ps1 -Fixture
adb -s emulator-5554 uninstall io.github.kespreme.carprobe
```

The fixture script requires an untouched debug app data directory. It creates three silent WAV files with the download manager's usual extension, cover art and an offline library. The runner force-stops Mine Music, checks the process has gone away and connects through Android's MediaBrowser. It tests the root, search support, downloads, readable artwork, playback from the middle of a list, the queue, skip, custom action presence, voice playback and a failed voice query. A successful run prints `PASS playback`. For a browse-only check on an empty install, omit the fixture step and run without `-Fixture`.

To check the original app, build with `--flavor bridge`, install `app-bridge-debug.apk`, seed with `fixture.py --bridge` and run `run.ps1 -Fixture -Bridge`.

This checks the media service only. Check layout, voice recognition and driver controls with a paired Android Auto phone before leaving beta.
