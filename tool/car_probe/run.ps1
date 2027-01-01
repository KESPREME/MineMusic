# Requires a fresh debug install, the probe built by build.ps1, and exclusive
# use of the disposable emulator. Run from the repo root.
param([switch]$Fixture, [switch]$Bridge)
$ErrorActionPreference = 'Stop'
$target = if ($Bridge) { 'com.example.music_streaming_app' } else { 'io.github.kespreme.minemusic' }
$client = 'io.github.kespreme.carprobe'
$device = 'emulator-5554'
& adb -s $device install -r build/car-probe/client.apk
if ($LASTEXITCODE) { throw 'Could not install test client' }
& adb -s $device shell am force-stop $target
if ($LASTEXITCODE) { throw 'Could not stop app' }
& adb -s $device shell pidof $target
if (!$LASTEXITCODE) { throw 'Mine Music is still running' }
$since = (& adb -s $device shell date '+%s').Trim()
& adb -s $device shell am start -W -n "$client/.CarProbe" --es target $target --ez fixture $Fixture.IsPresent.ToString().ToLowerInvariant()
if ($LASTEXITCODE) { throw 'Could not open test client' }
for ($attempt = 0; $attempt -lt 50; $attempt++) {
    Start-Sleep -Seconds 1
    $lines = & adb -s $device logcat -d -T "$since.000" -s MineCarProbe:I
    if ($lines -match 'PASS|FAIL') { break }
}
$lines
if (!($lines -match 'PASS')) { throw 'MediaBrowser probe failed' }
