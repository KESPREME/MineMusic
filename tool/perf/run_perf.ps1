<#
.SYNOPSIS
  Measures Mine Music's UI on an Android phone in profile mode and prints a table
  per scripted scenario (frames, build/raster p50/p90, 120 Hz %, frames over budget).

.DESCRIPTION
  Wraps `flutter drive --profile` over integration_test/perf_scenarios_test.dart and
  test_driver/perf_driver.dart, then `dart run tool/perf/report.dart`. Results land in
  build/perf/ (per-scenario JSON plus report-<timestamp>.md and .json).
  Read docs/PERF-HARNESS.md first.

.PARAMETER Fixture
  A local audio file (mp3, over 50 KB) to push to the phone. Without one (and none
  already on the phone) only the "_paused" half of each scenario runs.

.PARAMETER DeviceId
  adb serial. Needed only when more than one device is connected.

.PARAMETER Baseline
  An earlier build/perf/report-*.json. The report then adds a before -> after table.

.PARAMETER Label
  Free text printed in the report header (for example "master" or "after T3").

.PARAMETER Only
  Comma-separated scenario names for a quick run, e.g. "tabs,skip5".

.PARAMETER FramePolicy
  How the test binding schedules frames: benchmarkLive (default), fullyLive,
  fadePointers or onlyPumps. See the comment in perf_scenarios_test.dart.

.PARAMETER Apk
  A profile APK built earlier from integration_test/perf_scenarios_test.dart. The run
  installs it instead of building, so one build can be measured twice, and two
  builds can be measured turn about on a phone at the same temperature.

.PARAMETER ReportOnly
  Skip the phone and the run; rebuild the report from what is in build/perf.

.EXAMPLE
  .\tool\perf\run_perf.ps1 -Fixture C:\music\fixture.mp3 -Label master

.EXAMPLE
  .\tool\perf\run_perf.ps1 -Baseline build\perf\report-20260102-101500.json -Label branch
#>
[CmdletBinding()]
param(
    [string]$Fixture,
    [string]$DeviceId,
    [string]$Baseline,
    [string]$Label,
    [string]$Only,
    [ValidateSet('benchmarkLive', 'fullyLive', 'fadePointers', 'onlyPumps')]
    [string]$FramePolicy = 'benchmarkLive',
    [string]$Apk,
    [switch]$ReportOnly
)

$ErrorActionPreference = 'Stop'

$Package = 'com.example.music_streaming_app'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$OutDir = Join-Path $RepoRoot 'build\perf'
Set-Location $RepoRoot

function Stop-Perf([string]$Message, [int]$Code = 2) {
    Write-Host ''
    Write-Host "run_perf: $Message" -ForegroundColor Red
    exit $Code
}

function Find-Adb {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $roots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, (Join-Path $env:LOCALAPPDATA 'Android\Sdk'))
    foreach ($root in $roots) {
        if (-not $root) { continue }
        $candidate = Join-Path $root 'platform-tools\adb.exe'
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}

function Invoke-Report([string]$OutBase) {
    $reportArgs = @('run', 'tool/perf/report.dart', '--in', 'build/perf', '--out', $OutBase)
    if ($Label) { $reportArgs += @('--label', $Label) }
    if ($Baseline) { $reportArgs += @('--baseline', $Baseline) }
    & dart @reportArgs | Out-Host
    return $LASTEXITCODE
}

if ($Baseline) {
    if ($Baseline -like '*.md') { $Baseline = $Baseline -replace '\.md$', '.json' }
    if (-not (Test-Path $Baseline)) { Stop-Perf "Baseline not found: $Baseline" }
    $Baseline = (Resolve-Path $Baseline).Path
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$outBase = "build/perf/report-$stamp"

if ($ReportOnly) {
    $code = Invoke-Report $outBase
    exit $code
}

# ---- the phone ----------------------------------------------------------------------------

$adb = Find-Adb
if (-not $adb) {
    Stop-Perf ('adb was not found. Install the Android SDK platform-tools and put them on PATH ' +
        '(or set ANDROID_HOME), then run `adb devices`.')
}

$listing = & $adb devices
$ready = @()
$notReady = @()
foreach ($line in $listing) {
    if ($line -match '^(\S+)\s+(device|unauthorized|offline|no permissions.*)$') {
        if ($Matches[2] -eq 'device') { $ready += $Matches[1] } else { $notReady += "$($Matches[1]) ($($Matches[2]))" }
    }
}

if ($ready.Count -eq 0) {
    $why = 'No Android device is connected.'
    if ($notReady.Count -gt 0) { $why = "Found $($notReady -join ', '), but none is ready." }
    Stop-Perf ($why + "`n" +
        "  1. Phone: Settings > Developer options > USB debugging on.`n" +
        "  2. Plug it in by USB and accept the 'Allow USB debugging?' prompt.`n" +
        "  3. 'adb devices' must list it as 'device', then run this again.")
}

if ($DeviceId) {
    if ($ready -notcontains $DeviceId) { Stop-Perf "Device '$DeviceId' is not ready. Ready: $($ready -join ', ')" }
    $device = $DeviceId
} elseif ($ready.Count -eq 1) {
    $device = $ready[0]
} else {
    Stop-Perf "More than one device is ready ($($ready -join ', ')). Pass -DeviceId <serial>."
}

function Invoke-Adb {
    & $adb -s $device @args
}

$model = ((Invoke-Adb shell getprop ro.product.model) -join '').Trim()
$androidVersion = ((Invoke-Adb shell getprop ro.build.version.release) -join '').Trim()
Write-Host "Device: $model (Android $androidVersion), serial $device" -ForegroundColor Cyan

# ---- fixture ------------------------------------------------------------------------------

if ($Fixture) {
    if (-not (Test-Path $Fixture)) { Stop-Perf "Fixture not found: $Fixture" }
    $bytes = (Get-Item $Fixture).Length
    if ($bytes -lt 51200) {
        Stop-Perf "Fixture is $bytes bytes. The app treats audio files under 50 KB as corrupt; use a real track."
    }
    Write-Host 'Pushing the audio fixture...'
    Invoke-Adb push $Fixture /sdcard/Music/perf_fixture.mp3
    if ($LASTEXITCODE -ne 0) { Stop-Perf 'adb push failed.' }
    # A second copy in the app's own folder: readable without any storage permission.
    Invoke-Adb shell mkdir -p "/sdcard/Android/data/$Package/files" 2>$null
    Invoke-Adb push $Fixture "/sdcard/Android/data/$Package/files/perf_fixture.mp3" 2>$null | Out-Null
}

# Permissions only exist once the app is installed; on the very first run `flutter drive`
# installs it, so the grants below take effect from the second run (the app-folder copy
# of the fixture covers the first).
$installed = (Invoke-Adb shell pm list packages $Package) -match [regex]::Escape($Package)
if ($installed) {
    foreach ($perm in 'android.permission.READ_MEDIA_AUDIO', 'android.permission.READ_EXTERNAL_STORAGE',
        'android.permission.POST_NOTIFICATIONS') {
        Invoke-Adb shell pm grant $Package $perm 2>$null | Out-Null
    }
}

# ---- before: thermal and display ----------------------------------------------------------

function Get-Thermal {
    $info = [ordered]@{ Skin = $null; Battery = $null; Raw = @() }
    try {
        $therm = @(Invoke-Adb shell dumpsys thermalservice)
        $info.Raw += $therm
        # The list under "Cached temperatures" can be hours old; read the live one.
        $live = @()
        $seen = $false
        foreach ($line in $therm) {
            if ($line -match 'Current temperatures from HAL') { $seen = $true }
            if ($seen) { $live += $line }
        }
        if (-not $seen) { $live = $therm }
        $m = $live | Select-String -Pattern 'Temperature\{mValue=([-\d.]+), mType=3' | Select-Object -First 1
        if ($m) { $info.Skin = [double]$m.Matches[0].Groups[1].Value }
    } catch { }
    try {
        $battery = @(Invoke-Adb shell dumpsys battery)
        $m = $battery | Select-String -Pattern 'temperature:\s*(\d+)' | Select-Object -First 1
        if ($m) { $info.Battery = [double]$m.Matches[0].Groups[1].Value / 10 }
    } catch { }
    return $info
}

function Format-Thermal($t) {
    $skin = 'n/a'
    if ($null -ne $t.Skin) { $skin = "$($t.Skin) C" }
    $bat = 'n/a'
    if ($null -ne $t.Battery) { $bat = "$($t.Battery) C" }
    return "skin $skin, battery $bat"
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
Get-ChildItem $OutDir -Filter *.json -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike 'report-*' } | Remove-Item -Force

$thermalBefore = Get-Thermal
$displayLines = @()
try {
    $displayLines = @(Invoke-Adb shell dumpsys display | Select-String -Pattern 'refresh|mActiveMode|renderFrameRate' |
        Select-Object -First 8 | ForEach-Object { $_.Line.Trim() })
} catch { }
Write-Host "Thermal before: $(Format-Thermal $thermalBefore)"
foreach ($l in $displayLines) { Write-Host "  display: $l" }

# ---- run ----------------------------------------------------------------------------------

$stayOn = $null
try { $stayOn = ((Invoke-Adb shell settings get global stay_on_while_plugged_in) -join '').Trim() } catch { }
try {
    Invoke-Adb shell settings put global stay_on_while_plugged_in 7 | Out-Null
    Invoke-Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
} catch { }

$driveArgs = @(
    'drive', '--profile', '--no-dds', '--endless-trace-buffer', '-d', $device,
    '--driver=test_driver/perf_driver.dart',
    '--target=integration_test/perf_scenarios_test.dart',
    '--dart-define=PERF_TRACE=true',
    "--dart-define=PERF_FRAME_POLICY=$FramePolicy"
)
if ($Only) { $driveArgs += "--dart-define=PERF_ONLY=$Only" }
if ($Apk) {
    if (-not (Test-Path $Apk)) { Stop-Perf "APK not found: $Apk" }
    $driveArgs += "--use-application-binary=$((Resolve-Path $Apk).Path)"
}

Write-Host ''
Write-Host "flutter $($driveArgs -join ' ')" -ForegroundColor DarkGray
Write-Host 'Keep the phone awake, unlocked and untouched until this finishes.' -ForegroundColor Yellow
$driveExit = 1
try {
    & flutter @driveArgs
    $driveExit = $LASTEXITCODE
} finally {
    if ($stayOn -match '^\d+$') {
        try { Invoke-Adb shell settings put global stay_on_while_plugged_in $stayOn | Out-Null } catch { }
    }
}

# ---- after: thermal, then the report ------------------------------------------------------

$thermalAfter = Get-Thermal
Write-Host "Thermal after:  $(Format-Thermal $thermalAfter)"
$thermalBefore.Raw | Set-Content (Join-Path $OutDir 'thermal-before.txt')
$thermalAfter.Raw | Set-Content (Join-Path $OutDir 'thermal-after.txt')

if ($driveExit -ne 0) {
    Write-Host "flutter drive exited with $driveExit; reporting whatever it wrote." -ForegroundColor Yellow
}

if (-not $Label) { $Label = $model }
$reportExit = Invoke-Report $outBase
if ($reportExit -ne 0) {
    Stop-Perf 'No results to report. Read the flutter drive output above for the first error.' 3
}

$deviceSection = @(
    '',
    '## Device',
    '',
    "- model: $model (Android $androidVersion), serial $device",
    "- thermal before: $(Format-Thermal $thermalBefore)",
    "- thermal after: $(Format-Thermal $thermalAfter)"
)
foreach ($l in $displayLines) { $deviceSection += "- display: $l" }
Add-Content -Path (Join-Path $RepoRoot "$outBase.md") -Value $deviceSection

if ($driveExit -ne 0) { exit $driveExit }
