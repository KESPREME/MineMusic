# A second APK, deliberately outside the app's Gradle sources. Run from the repo root.
param(
    [string]$Sdk = "$env:LOCALAPPDATA/Android/Sdk",
    [string]$Jdk = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$env:JAVA_HOME = $Jdk
$tools = "$Sdk/build-tools/36.0.0"
$platform = "$Sdk/platforms/android-36/android.jar"
$probe = (New-Item -Force -ItemType Directory build/car-probe).FullName
& "$Jdk/bin/javac" --release 11 -classpath $platform -d $probe "$PSScriptRoot/CarProbe.java"
if ($LASTEXITCODE) { throw 'javac failed' }
$classes = (Get-ChildItem "$probe/io/github/kespreme/carprobe" -Filter '*.class').FullName
& "$tools/d8.bat" --min-api 24 --lib $platform --output $probe @classes
if ($LASTEXITCODE) { throw 'd8 failed' }
& "$tools/aapt2.exe" link -I $platform --manifest "$PSScriptRoot/AndroidManifest.xml" -o "$probe/client.apk"
if ($LASTEXITCODE) { throw 'aapt failed' }
& "$Jdk/bin/jar" uf "$probe/client.apk" -C $probe classes.dex
if ($LASTEXITCODE) { throw 'jar failed' }
& "$tools/apksigner.bat" sign --ks "$HOME/.android/debug.keystore" --ks-key-alias androiddebugkey --ks-pass pass:android "$probe/client.apk"
if ($LASTEXITCODE) { throw 'debug signing failed' }
