// The NATIVE MIX LAB: the mixes AutoMix would make between real songs, rendered by the code the phone
// runs (analyser and planner in Dart, renderer in C++), written as WAV files to listen to and measure.
//
// Skipped unless MIX_LAB_SONGS names a folder of songs (the repo carries no music). Needs ffmpeg on the
// PATH and the host renderer (tool/mix_render).
//
//   $env:MIX_LAB_SONGS = 'D:\songs'; $env:MIX_LAB_WORK = 'D:\lab_out'
//   flutter test --no-pub test/lab/native_mix_lab_test.dart
//
// Optional: MIX_LAB_PAIRS "0-3,4-1" (indexes into the sorted song list; default: a ring over all songs),
// MIX_LAB_LENGTH (quick | balanced | long), MIX_RENDER (the renderer's path).
//
// Per pair, in MIX_LAB_WORK/mixes: NN_x-y.wav (10 s of the outgoing song, the mix, 10 s of the incoming
// one), NN_x-y.a.wav and .b.wav (the mix with the other song silent, to measure each side alone) and
// NN_x-y.json (the plan), NN_x-y.meta (which landmarks the pair has); MIX_LAB_WORK/analysis/ holds
// each song's analysis. tool/mix_render/measure_lab.py turns them into numbers.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/mix_landmarks.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

const int _hz = 48000;
const int _aroundMs = 10000;

class _Song {
  _Song(this.name, this.pcm, this.analysis);
  final String name;
  final File pcm; // 48 kHz stereo s16le
  final TrackAnalysis analysis;
  int get durationMs => pcm.lengthSync() ~/ 4 * 1000 ~/ _hz;
}

Future<void> _ffmpeg(String from, int rate, File to) async {
  if (to.existsSync() && to.lengthSync() > 0) return;
  final r = await Process.run('ffmpeg',
      ['-v', 'error', '-y', '-i', from, '-ac', '2', '-ar', '$rate', '-f', 's16le', to.path]);
  if (r.exitCode != 0) throw StateError('ffmpeg failed on $from: ${r.stderr}');
}

Future<_Song> _song(File f, Directory work) async {
  final name = f.uri.pathSegments.last.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
  final full = File('${work.path}/pcm/$name.48k');
  final low = File('${work.path}/pcm/$name.11k');
  await Future.wait([_ffmpeg(f.path, _hz, full), _ffmpeg(f.path, 11025, low)]);
  final ms = full.lengthSync() ~/ 4 * 1000 ~/ _hz;
  return _Song(name, full, analyzePcmFile(low.path, name, ms)!);
}

/// Frames [from, to) of [s] as interleaved 16-bit bytes, silence outside the song.
Uint8List _frames(_Song s, int from, int to) {
  final out = Uint8List(math.max(0, to - from) * 4);
  final lo = math.max(0, from), hi = math.min(s.pcm.lengthSync() ~/ 4, to);
  if (hi <= lo) return out;
  final f = s.pcm.openSync()..setPositionSync(lo * 4);
  out.setRange((lo - from) * 4, (hi - from) * 4, f.readSync((hi - lo) * 4));
  f.closeSync();
  return out;
}

void _wav(File to, List<Uint8List> parts) {
  final n = parts.fold<int>(0, (a, p) => a + p.length);
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + n, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 2, Endian.little);
  h.setUint32(24, _hz, Endian.little);
  h.setUint32(28, _hz * 4, Endian.little);
  h.setUint16(32, 4, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, n, Endian.little);
  final b = BytesBuilder(copy: false)..add(h.buffer.asUint8List());
  parts.forEach(b.add);
  to.writeAsBytesSync(b.takeBytes());
}

/// The samples of a PCM16 WAV the renderer wrote.
Uint8List _data(File f) {
  final b = f.readAsBytesSync();
  final d = ByteData.sublistView(b);
  var at = 12;
  while (String.fromCharCodes(b.sublist(at, at + 4)) != 'data') {
    at += 8 + d.getUint32(at + 4, Endian.little);
  }
  return b.sublist(at + 8, at + 8 + d.getUint32(at + 4, Endian.little));
}

void main() {
  final env = Platform.environment;
  final from = env['MIX_LAB_SONGS'];
  test('native mix lab', () async {
    final work = Directory(env['MIX_LAB_WORK'] ?? 'build/mix_lab');
    final mixes = Directory('${work.path}/mixes')..createSync(recursive: true);
    Directory('${work.path}/pcm').createSync(recursive: true);
    final exe = File(env['MIX_RENDER'] ?? 'build/mix_render/Release/mix_render${Platform.isWindows ? '.exe' : ''}').absolute.path.replaceAll('/', Platform.pathSeparator);
    final files = Directory(from!)
        .listSync()
        .whereType<File>()
        .where((f) => RegExp(r'\.(mp3|m4a|flac|opus|ogg|wav)$', caseSensitive: false).hasMatch(f.path))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final length = env['MIX_LAB_LENGTH'] == null ? null : MixLength.values.byName(env['MIX_LAB_LENGTH']!);
    final pairs = env['MIX_LAB_PAIRS'] == null
        ? [for (var i = 0; i < files.length; i++) (i, (i + 1) % files.length)]
        : [
            for (final p in env['MIX_LAB_PAIRS']!.split(','))
              (int.parse(p.split('-')[0]), int.parse(p.split('-')[1])),
          ];
    final songs = <int, _Song>{};
    for (final i in {for (final p in pairs) ...[p.$1, p.$2]}) {
      final s = songs[i] = await _song(files[i], work);
      final a = s.analysis;
      File('${work.path}/analysis/${s.name}.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(a.encode());
      // ignore: avoid_print
      print('${'$i'.padLeft(2)} ${s.name.padRight(16)} ${a.bpm.toStringAsFixed(2).padLeft(7)} BPM conf '
          '${a.beatConfidence.toStringAsFixed(2)} ${a.key.padLeft(3)} ${a.integratedLufs.toStringAsFixed(1)} LUFS '
          'out ${a.mixOutMs} end ${a.contentEndMs}/${s.durationMs}');
    }
    for (var n = 0; n < pairs.length; n++) {
      final (i, j) = pairs[n];
      final a = songs[i]!, b = songs[j]!;
      final r = MixPlanRequest(
        request: PlanRequest(
          durationMs: a.durationMs,
          nextDurationMs: b.durationMs,
          style: TransitionStyle.automix,
          crossfadeMs: 6000,
          matchTempo: true,
          mixLength: length,
          outgoing: a.analysis,
          incoming: b.analysis,
        ),
        outId: a.name,
        inId: b.name,
      );
      final plan = MixPlanner.plan(r);
      if (plan == null || plan.type == MixType.gapless) continue;
      final base = '${mixes.path}/${'$n'.padLeft(2, '0')}_${a.name}-${b.name}';
      File('$base.json').writeAsStringSync(plan.encode());
      final end = a.analysis.contentEndMs > 0 ? math.min(a.analysis.contentEndMs, a.durationMs - 250) : a.durationMs - 250;
      File('$base.meta').writeAsStringSync(jsonEncode({
        'anchor': MixLandmarks.anchorMs(b.analysis),
        'outro': a.analysis.mixOutMs > 0 && a.analysis.mixOutMs < end - 3000 ? a.analysis.mixOutMs : null,
        'contentEnd': end,
        'confOut': a.analysis.beatConfidence,
        'confIn': b.analysis.beatConfidence,
        'bpmOut': a.analysis.bpm,
      }));
      int fr(num ms) => (ms * _hz / 1000).round();
      final t0 = fr(plan.takeoverMs), cue = fr(plan.cueMs);
      final region = fr(NativeMixer.regionMsFor(plan) + 500);
      final inA = _frames(a, t0, t0 + fr(plan.mixEndMs * 1.3));
      final inB = _frames(b, cue, cue + region);
      final fa = File('$base.ina'), fb = File('$base.inb'), za = File('$base.za'), zb = File('$base.zb');
      _wav(fa, [inA]);
      _wav(fb, [inB]);
      _wav(za, [Uint8List(inA.length)]);
      _wav(zb, [Uint8List(inB.length)]);
      Future<String> render(File x, File y, String to) async {
        final p = await Process.run(exe, ['render', '$base.json', x.path, y.path, to, '--pcm16']);
        if (p.exitCode != 0) fail('$base: ${p.stderr}');
        return p.stdout as String;
      }

      final said = (await Future.wait(
          [render(fa, fb, '$base.mix'), render(fa, zb, '$base.a.wav'), render(za, fb, '$base.b.wav')]))[0];
      final resume = fr(double.parse(RegExp(r'resumeMs ([0-9.]+)').firstMatch(said)!.group(1)!));
      _wav(File('$base.wav'), [
        _frames(a, t0 - fr(_aroundMs), t0),
        _data(File('$base.mix')),
        _frames(b, resume, resume + fr(_aroundMs)),
      ]);
      for (final f in [fa, fb, za, zb, File('$base.mix')]) {
        try {
          f.deleteSync();
        } on FileSystemException {
          // Windows may still be scanning it; the next run overwrites it.
        }
      }
      final why = MixPlanner.beatRefusal(r);
      // ignore: avoid_print
      print('${plan.type.name} ${a.name} -> ${b.name}  take ${plan.takeoverMs} out ${plan.outEndMs} cue ${plan.cueMs} '
          'swap ${plan.handoffMs} mix ${plan.mixMs} level ${plan.levelDb}'
          '${MixPlanner.isVocalRide(plan) ? ' RIDE' : ''}${plan.echoMs > 0 ? ' echo' : ''}'
          '${plan.outRate.isEmpty ? '' : ' x${plan.outRate.points.last.value.toStringAsFixed(3)}'}'
          '${why.isEmpty ? '' : '  ($why)'}');
    }
  }, skip: from == null ? 'set MIX_LAB_SONGS to a folder of songs' : false, timeout: Timeout.none);
}
