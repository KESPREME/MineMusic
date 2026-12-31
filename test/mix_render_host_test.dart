import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';

import 'mix_planner_fixtures.dart';

/// THE DART <-> C++ CONTRACT AND THE RENDER TESTS, FROM `flutter test`.
///
/// The renderer is C++ (packages/just_audio/android/src/main/cpp) and its offline tests
/// T0-T8 are a host program, `tool/mix_render`. This file (a) runs that program when it
/// has been built, so one `flutter test` covers the audio, and (b) feeds it plans made by
/// the real Dart planner, which is the check that the two languages agree on the plan's
/// JSON, on the mix length and on where the incoming song resumes.
///
/// Not built = skipped, with the commands in the skip message. Build it with
///   cmake -S tool/mix_render -B build/mix_render
///   cmake --build build/mix_render --config Release
/// (or point MIX_RENDER at the executable).

const int _rate = 48000;

String? _findCli() {
  final fromEnv = Platform.environment['MIX_RENDER'];
  final candidates = <String>[
    if (fromEnv != null && fromEnv.isNotEmpty) fromEnv,
    'build/mix_render/Release/mix_render.exe',
    'build/mix_render/Release/mix_render',
    'build/mix_render/mix_render',
    'build/mix_render/RelWithDebInfo/mix_render.exe',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return File(c).absolute.path;
  }
  return null;
}

final String? _cli = _findCli();
final String _skip = _cli != null
    ? ''
    : 'mix_render is not built: cmake -S tool/mix_render -B build/mix_render && '
        'cmake --build build/mix_render --config Release (or set MIX_RENDER)';

/// A stereo float32 WAV.
Uint8List _wavFloat(Float32List interleaved) {
  final data = interleaved.buffer.asUint8List(interleaved.offsetInBytes, interleaved.lengthInBytes);
  final b = BytesBuilder();
  void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  b.add(ascii.encode('RIFF'));
  u32(36 + data.length);
  b.add(ascii.encode('WAVEfmt '));
  u32(16);
  u16(3);
  u16(2);
  u32(_rate);
  u32(_rate * 8);
  u16(8);
  u16(32);
  b.add(ascii.encode('data'));
  u32(data.length);
  b.add(data);
  return b.toBytes();
}

class _Wav {
  _Wav(this.format, this.bits, this.frames, this.samples);
  final int format;
  final int bits;
  final int frames;

  /// Interleaved, as floats in -1..1.
  final Float64List samples;
}

_Wav _readWav(File f) {
  final bytes = f.readAsBytesSync();
  final d = ByteData.sublistView(bytes);
  expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
  var pos = 12;
  var format = 0, bits = 0;
  while (pos + 8 <= bytes.length) {
    final id = ascii.decode(bytes.sublist(pos, pos + 4));
    final size = d.getUint32(pos + 4, Endian.little);
    if (id == 'fmt ') {
      format = d.getUint16(pos + 8, Endian.little);
      bits = d.getUint16(pos + 22, Endian.little);
    } else if (id == 'data') {
      final n = size ~/ (bits ~/ 8);
      final out = Float64List(n);
      for (var i = 0; i < n; i++) {
        out[i] = bits == 16
            ? d.getInt16(pos + 8 + 2 * i, Endian.little) / 32768.0
            : d.getFloat32(pos + 8 + 4 * i, Endian.little);
      }
      return _Wav(format, bits, n ~/ 2, out);
    }
    pos += 8 + size + (size & 1);
  }
  fail('no data chunk in ${f.path}');
}

/// A 220 Hz tone with a click on every beat, [ms] long, in both channels.
Float32List _song(double freq, double bpm, double ms, {double amp = 0.3}) {
  final n = (ms * _rate / 1000).round();
  final out = Float32List(2 * n);
  final beat = (60 * _rate / bpm).round();
  for (var i = 0; i < n; i++) {
    var v = amp * math.sin(2 * math.pi * freq * i / _rate);
    final k = i % beat;
    if (k < 48) v += 0.4 * math.sin(2 * math.pi * 4000 * k / _rate) * (0.5 - 0.5 * math.cos(2 * math.pi * k / 48));
    out[2 * i] = v;
    out[2 * i + 1] = v;
  }
  return out;
}

class _Run {
  _Run(this.exit, this.stdout, this.stderr, this.out);
  final int exit;
  final String stdout;
  final String stderr;
  final File out;
}

Future<_Run> _render(Directory dir, MixPlan plan, Float32List a, Float32List b,
    {List<String> flags = const <String>[], String name = 'out'}) async {
  File('${dir.path}/plan.json').writeAsStringSync(plan.encode());
  File('${dir.path}/a.wav').writeAsBytesSync(_wavFloat(a));
  File('${dir.path}/b.wav').writeAsBytesSync(_wavFloat(b));
  final out = File('${dir.path}/$name.wav');
  final r = await Process.run(_cli!, <String>[
    'render',
    '${dir.path}/plan.json',
    '${dir.path}/a.wav',
    '${dir.path}/b.wav',
    out.path,
    ...flags,
  ]);
  return _Run(r.exitCode, r.stdout as String, r.stderr as String, out);
}

/// cueMs + the integral of the plan's rate over the mix: where the incoming song resumes.
double _resumeMs(MixPlan p) {
  const step = 0.05;
  var s = 0.0;
  final end = p.mixEndMs;
  for (var t = 0.0; t < end; t += step) {
    s += p.inRate.valueAt(t + step / 2, whenEmpty: 1.0) * math.min(step, end - t);
  }
  return p.cueMs + s;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('mix_render_host_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the C++ render tests T0-T18 pass', () async {
    final r = await Process.run(_cli!, <String>['--test']);
    // ignore: avoid_print
    if (r.exitCode != 0) print('${r.stdout}\n${r.stderr}');
    expect(r.exitCode, 0);
    // 11 until AutoMix v4 added T12-T18, which also take the run from about half a minute to a minute.
    expect(r.stdout, contains('18 of 18 render tests passed'));
  }, skip: _skip.isEmpty ? false : _skip, timeout: const Timeout(Duration(seconds: 300)));

  test('the resampler tests R1-R5 pass', () async {
    final r = await Process.run(_cli!, <String>['--resampler-test']);
    // ignore: avoid_print
    if (r.exitCode != 0) print('${r.stdout}\n${r.stderr}');
    expect(r.exitCode, 0);
    expect(r.stdout, contains('resampler tests passed'));
    expect(r.stdout, isNot(contains('FAIL')));
  }, skip: _skip.isEmpty ? false : _skip);

  test('the toolchain self-test passes', () async {
    final r = await Process.run(_cli!, <String>['--self-test']);
    expect(r.exitCode, 0, reason: '${r.stdout}');
    expect(r.stdout, contains('self-test: ok'));
  }, skip: _skip.isEmpty ? false : _skip);

  group('the bass changes hands without a hole', () {
    Float32List tone(double freq, double ms) {
      final n = (ms * _rate / 1000).round();
      final out = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        out[2 * i] = out[2 * i + 1] = 0.2 * math.sin(2 * math.pi * freq * i / _rate);
      }
      return out;
    }

    // Over one period of the 23 Hz between 60 and 83 Hz their cross term averages out.
    double powerDb(_Wav w, double atMs) {
      final n = (_rate / 23).round();
      final from = (atMs * _rate / 1000).round() - n ~/ 2;
      var sum = 0.0;
      for (var i = from; i < from + n; i++) {
        sum += w.samples[2 * i] * w.samples[2 * i];
      }
      return 10 * math.log(sum / n) / math.ln10;
    }

    for (final c in <(String, double, MixType)>[('B', 120, MixType.beat), ('F', 145, MixType.filter)]) {
      test('type ${c.$1}: equal tones at 60 and 83 Hz hold their power through the handoff', () async {
        final plan = MixPlanner.plan(fixtureRequest(
          outgoing: outgoingSong(lufs: -14),
          incoming: incomingSong(bpm: c.$2, lufs: -14),
        ))!;
        expect(plan.type, c.$3);
        final swap = plan.handoffMs.toDouble();
        final ms = plan.mixEndMs + 4000;
        // Each song alone, their powers added: the gains do not depend on the signal, and two tones
        // whose levels move within a window would not average out of each other's power.
        final silence = Float32List(tone(60, ms).length);
        final runA = await _render(dir, plan, tone(60, ms), silence, name: 'a_alone');
        expect(runA.exit, 0, reason: runA.stderr);
        final runB = await _render(dir, plan, silence, tone(83, ms), name: 'b_alone');
        expect(runB.exit, 0, reason: runB.stderr);
        final a = _readWav(runA.out), b = _readWav(runB.out);
        double both(double atMs) =>
            10 * math.log(math.pow(10, powerDb(a, atMs) / 10) + math.pow(10, powerDb(b, atMs) / 10)) / math.ln10;
        final before = both(swap - 900);
        for (var t = swap - 700; t <= swap + 200; t += 5) {
          expect(both(t), closeTo(before, 1.5), reason: '${t - swap} ms from the swap');
        }
        for (var t = 0.0; t <= plan.outGain.endMs; t += 1) {
          if (t >= swap - 81 && t <= swap + 1) continue;
          expect(plan.outLowDb.valueAt(t) > -12 && plan.inLowDb.valueAt(t) > -12, isFalse, reason: 'two basses at $t');
        }
      }, skip: _skip.isEmpty ? false : _skip);
    }
  });

  group('plans from the Dart planner render to the planned length', () {
    final aSong = _song(220, 120, 24000);
    final bSong = _song(330, 126, 30000, amp: 0.2);

    MixPlan beat() => MixPlanner.plan(fixtureRequest(
          outgoing: outgoingSong(),
          incoming: incomingSong(),
        ))!;

    test('type B: the mix is mixMs long, resumes where the rate integral says, starts as A', () async {
      final plan = beat();
      expect(plan.type, MixType.beat);
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      final wav = _readWav(run.out);
      expect(wav.format, 3);
      expect(wav.frames, (plan.mixEndMs * _rate / 1000).round());

      final m = RegExp(r'resumeMs ([0-9.]+)').firstMatch(run.stdout);
      expect(m, isNotNull, reason: run.stdout);
      expect(double.parse(m!.group(1)!), closeTo(_resumeMs(plan), 0.25));

      // At mix time 0 the incoming gain is 0 and nothing else is on: the output is A. This also
      // pins the renderer's limiter delay as compensated, to the sample.
      var worst = 0.0;
      for (var i = 0; i < 240; i++) {
        worst = math.max(worst, (wav.samples[2 * i] - aSong[2 * i]).abs());
      }
      expect(worst, lessThan(1e-3));

      var peak = 0.0;
      for (final v in wav.samples) {
        expect(v.isFinite, isTrue);
        peak = math.max(peak, v.abs());
      }
      expect(peak, lessThan(0.9), reason: 'the -1 dBTP limiter ceiling');
    });

    test('type F (tempos too far apart to lock) with a level release renders the 8 s release too', () async {
      final plan = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(lufs: -14),
        incoming: incomingSong(bpm: 145, lufs: -20),
      ))!;
      expect(plan.type, MixType.filter);
      expect(plan.levelDb, 3.0, reason: 'a quiet intro is lifted by 3 dB at most');
      expect(plan.outHpHz.isNotEmpty && plan.inHpHz.isNotEmpty, isTrue);
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      expect(_readWav(run.out).frames, (plan.mixEndMs * _rate / 1000).round());
      expect(plan.mixMs, 16000 + MixPlanner.levelReleaseMs, reason: '8 bars of 120 BPM, then the release');
    });

    test('the real 32-beat B (8 bars = 16 s) renders: planned length, both songs on one tempo curve, finite, under the ceiling', () async {
      final plan = beat();
      expect(plan.type, MixType.beat);
      expect(plan.outEndMs! - plan.takeoverMs, 16000);
      // The outgoing tempo is held for the first fifth, the incoming one for the last: no glide after.
      final d = plan.outGain.endMs;
      expect(plan.inRate.points[1].tMs, closeTo(0.2 * d, 0.1));
      expect(plan.outRate.points[2].tMs, closeTo(0.8 * d, 0.1));
      expect(plan.inRate.points.last.value, 1);
      expect(plan.mixEndMs, closeTo(d, 0.1));
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      final wav = _readWav(run.out);
      expect(wav.frames, (plan.mixEndMs * _rate / 1000).round());
      var peak = 0.0;
      for (final v in wav.samples) {
        expect(v.isFinite, isTrue);
        peak = math.max(peak, v.abs());
      }
      expect(peak, lessThan(0.9), reason: 'the -1 dBTP limiter ceiling');
      // The outgoing song is at full level to the middle, the incoming one from 55 %: the EQ makes the room.
      expect(plan.outGain.valueAt(0.5 * d), 1);
      expect(plan.outGain.valueAt(d), closeTo(0, 1e-6));
      expect(plan.inGain.valueAt(0.55 * d), closeTo(1, 1e-6));
    });

    test('the real 8-bar F (110 BPM = 17.5 s, no beat match) renders: planned length, sweeps over all of it, finite', () async {
      final plan = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(bpm: 110, confidence: 0.4, lufs: -14),
        incoming: incomingSong(bpm: 110, lufs: -14),
      ))!;
      expect(plan.type, MixType.filter);
      expect(plan.outEndMs! - plan.takeoverMs, closeTo(17455, 1));
      expect(plan.outHpHz.endMs, closeTo(plan.outGain.endMs, 0.2), reason: 'the sweep runs over the whole overlap');
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      final wav = _readWav(run.out);
      expect(wav.frames, (plan.mixEndMs * _rate / 1000).round());
      expect(wav.samples.every((v) => v.isFinite), isTrue);
    });

    test('type X (no analysis: the Mix length) renders to the planned length', () async {
      final plan = MixPlanner.plan(fixtureRequest())!;
      expect(plan.type, MixType.crossfade);
      expect(plan.mixMs, 10000);
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      expect(_readWav(run.out).frames, (plan.mixEndMs * _rate / 1000).round());
    });

    test('type S (a hard ending) renders to the planned length', () async {
      final plan = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(hardEnd: true),
        incoming: incomingSong(),
      ))!;
      expect(plan.type, MixType.segue);
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      expect(_readWav(run.out).frames, (plan.mixEndMs * _rate / 1000).round());
      expect(plan.mixMs, 250);
    });

    test('type G renders nothing: the sink stays in PASS', () async {
      final plan = MixPlanner.plan(fixtureRequest(albumSequential: true))!;
      expect(plan.type, MixType.gapless);
      final run = await _render(dir, plan, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      expect(_readWav(run.out).frames, 0);
    });

    test('--pcm16 writes 16-bit PCM within 2 LSB of the float render (TPDF dither)', () async {
      final plan = beat();
      final f = await _render(dir, plan, aSong, bSong, name: 'float');
      final p = await _render(dir, plan, aSong, bSong, flags: <String>['--pcm16'], name: 'pcm16');
      expect(f.exit, 0);
      expect(p.exit, 0, reason: p.stderr);
      final wf = _readWav(f.out), wp = _readWav(p.out);
      expect(wp.format, 1);
      expect(wp.bits, 16);
      expect(wp.frames, wf.frames);
      var worst = 0.0;
      for (var i = 0; i < wf.samples.length; i++) {
        worst = math.max(worst, (wp.samples[i] - wf.samples[i]).abs());
      }
      expect(worst * 32768, lessThan(2.01));
      expect(worst * 32768, greaterThan(0.4), reason: 'the dither is really there');
    });

    test('the CLI refuses an invalid plan and says why', () async {
      const bad = MixPlan(
        id: 'bad',
        type: MixType.crossfade,
        outId: 'a',
        inId: 'b',
        takeoverMs: 0,
        cueMs: 0,
        outGain: MixEnvelope([MixPoint(0, 1), MixPoint(500, 1), MixPoint(400, 0)]),
      );
      final run = await _render(dir, bad, aSong, bSong);
      expect(run.exit, isNot(0));
      expect(run.stderr, contains('strictly increasing'));
    });

    test('the CLI renders LP/HP envelopes (the F blend) to the planned length, finite', () async {
      const f = MixPlan(
        id: 'f',
        type: MixType.filter,
        outId: 'a',
        inId: 'b',
        takeoverMs: 0,
        cueMs: 0,
        outGain: MixEnvelope([MixPoint(0, 1), MixPoint(500, 0)]),
        inGain: MixEnvelope([MixPoint(0, 0), MixPoint(500, 1)]),
        outLpHz: MixEnvelope([MixPoint(0, 7000), MixPoint(500, 300, MixCurve.exp)]),
        inHpHz: MixEnvelope([MixPoint(0, 1200), MixPoint(300, 20, MixCurve.exp)]),
      );
      final run = await _render(dir, f, aSong, bSong);
      expect(run.exit, 0, reason: run.stderr);
      final wav = _readWav(run.out);
      expect(wav.frames, (500 * _rate / 1000).round());
      expect(wav.samples.every((v) => v.isFinite), isTrue);
    });
  }, skip: _skip.isEmpty ? false : _skip);
}
