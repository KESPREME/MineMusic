"""Seed a fresh, debuggable emulator install with three silent WAV files."""
import base64
import io
import sys
import json
import struct
import subprocess
import wave
import zlib
from xml.sax.saxutils import escape

APP = "com.example.music_streaming_app" if "--bridge" in sys.argv else "io.github.kespreme.minemusic"
ADB = ["adb", "-s", "emulator-5554", "shell", "-T"]


def run(command, data=b""):
    return subprocess.run(ADB + [f"run-as {APP} sh -c '{command}'"],
                          input=data, stdout=subprocess.PIPE, check=True).stdout


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data +
            struct.pack(">I", zlib.crc32(kind + data)))


def seed():
    run("test ! -e shared_prefs/FlutterSharedPreferences.xml && "
        "test ! -e files/offline_music && mkdir -p shared_prefs files/offline_music")
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as out:
        out.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        out.writeframes(bytes(30 * 16000 * 2))
    cover = (b"\x89PNG\r\n\x1a\n" +
             chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0)) +
             chunk(b"IDAT", zlib.compress((b"\0" + b"\x90\x10\xE0" * 64) * 64)) +
             chunk(b"IEND", b""))
    records = []
    for n in range(1, 4):
        key = f"carprobe00{n}"
        path = f"files/offline_music/{key}"
        run(f"base64 -d > {path}.mp3", base64.b64encode(buffer.getvalue()))
        run(f"base64 -d > {path}.jpg", base64.b64encode(cover))
        records.append(dict(id=key, filePath=f"/data/user/0/{APP}/{path}.mp3",
                            artPath=f"/data/user/0/{APP}/{path}.jpg",
                            track=dict(id=key, trackName=f"Fixture {n}",
                                       artistName="Test", albumName="Trip",
                                       source="youtube", durationMs=30000)))
    prefs = f"""<map>
    <boolean name="flutter.offlineMode" value="true" />
    <boolean name="flutter.userManuallySetOffline" value="true" />
    <boolean name="flutter.autoplayEnabled" value="false" />
    <string name="flutter.downloadedTracks">{escape(json.dumps(records))}</string>
    </map>"""
    run("cat > shared_prefs/FlutterSharedPreferences.xml", prefs.encode())


if __name__ == "__main__":
    seed()
