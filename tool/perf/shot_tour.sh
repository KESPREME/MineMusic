#!/usr/bin/env bash
# Screenshots of the screens integration_test/layer_probe_test.dart stops at.
#
#   flutter build apk --profile --target-platform android-arm64 \
#     --target=integration_test/layer_probe_test.dart
#   tool/perf/shot_tour.sh <serial> <out-dir>
#
# Installs the built APK, starts it, and takes one picture per `SHOT <name>` line.
# The phone must be unlocked and left alone. Also leaves the LAYER lines in
# <out-dir>/layers.txt.
set -eu
export MSYS_NO_PATHCONV=1
serial=$1
out=$2
pkg=io.github.kespreme.minemusic
apk=${APK:-build/app/outputs/flutter-apk/app-standard-profile.apk}
mkdir -p "$out"
adb -s "$serial" install -r -d "$apk" >/dev/null
adb -s "$serial" shell am force-stop $pkg
# The system's own media messages push the SHOT lines out of a small buffer.
adb -s "$serial" logcat -G 16M
adb -s "$serial" logcat -c
adb -s "$serial" shell am start -n $pkg/com.example.music_streaming_app.MainActivity >/dev/null
seen=""
deadline=$((SECONDS + 240))
while [ $SECONDS -lt $deadline ]; do
  for name in $(adb -s "$serial" logcat -d -s flutter | sed -n 's/.*SHOT \([A-Za-z0-9_-]*\).*/\1/p'); do
    case " $seen " in
      *" $name "*) continue ;;
    esac
    seen="$seen $name"
    [ "$name" = end ] && break 2
    sleep 0.4
    adb -s "$serial" exec-out screencap -p >"$out/$name.png"
    echo "shot $name"
  done
  sleep 0.3
done
adb -s "$serial" logcat -d -s flutter | grep LAYER >"$out/layers.txt" || true
adb -s "$serial" shell am force-stop $pkg
echo "done: $out"
