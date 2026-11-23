// Device probe for the AutoMix native hook (P1a). Not part of the app build.
//
//   flutter run -d <device> -t tool/mix_render/device_probe.dart
//
// Runs once and prints every line twice: on screen and to the log with the tag
// MIXPROBE (adb logcat -s flutter | findstr MIXPROBE). It checks, on the real
// device: the native library loads, its self-test passes, a just_audio player's
// sink registers under the player's audio session id, the PCM dump writes, and
// AutoMix mode flips. It plays a generated 2 s tone, so it needs no network and
// no files.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'package:music_streaming_app/services/transition/native_mixer.dart';

void main() => runApp(const MaterialApp(home: _Probe()));

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  final _lines = <String>[];

  void _log(String line) {
    debugPrint('MIXPROBE $line');
    if (mounted) setState(() => _lines.add(line));
  }

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final mixer = NativeMixer();
    AudioPlayer? player;
    try {
      _log('ping: ${await mixer.ping()}');
      final report = await mixer.selfTest();
      _log('selfTest: $report (passed ${NativeMixer.selfTestPassed(report)})');

      final dir = await getTemporaryDirectory();
      final wav = File('${dir.path}/probe_tone.wav');
      await wav.writeAsBytes(_toneWav(seconds: 2));

      player = AudioPlayer();
      await player.setFilePath(wav.path);
      final session = player.androidAudioSessionId;
      _log('player audio session id: $session');

      _log('setDump(true): ${await mixer.setDump(true)}');
      unawaited(player.play());
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final playing = await mixer.ping();
      _log('ping while playing: $playing');
      _log('sink registered for the session: '
          '${session != null && (playing?.sessions.contains(session) ?? false)}');

      _log('setAutoMixMode(true): ${await mixer.setAutoMixMode(true)}');
      _log('ping with AutoMix on: ${await mixer.ping()}');
      await Future<void>.delayed(const Duration(milliseconds: 1200));

      _log('setDump(false): ${await mixer.setDump(false)}');
      _log('setAutoMixMode(false): ${await mixer.setAutoMixMode(false)}');
      final dump = Directory('${dir.path}/mixdump');
      if (dump.existsSync()) {
        for (final f in dump.listSync().whereType<File>()) {
          _log('dump file: ${f.uri.pathSegments.last} ${f.lengthSync()} bytes');
        }
      } else {
        _log('dump directory missing');
      }
    } catch (e, st) {
      _log('error: $e\n$st');
    } finally {
      await player?.dispose();
      _log('done');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('AutoMix native probe')),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [for (final l in _lines) Text(l)],
        ),
      );
}

/// 16-bit mono 44.1 kHz sine, half scale.
Uint8List _toneWav({required int seconds}) {
  const rate = 44100;
  final n = rate * seconds;
  final data = ByteData(44 + n * 2);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + n * 2, Endian.little);
  ascii(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    final v = (math.sin(2 * math.pi * 440 * i / rate) * 16000).round();
    data.setInt16(44 + i * 2, v, Endian.little);
  }
  return data.buffer.asUint8List();
}
