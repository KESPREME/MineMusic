// lib/services/transition/mix_plan.dart
//
// MixPlan: what Dart sends the native mixer, once, for one transition
// (docs/PLAN-automix-v2.md section 3.4). Pure data with a JSON form the C++ renderer
// (packages/just_audio/android/src/main/cpp/mix_plan.cpp) reads with the same
// validation, so the planner is unit-testable and the very plan a test checks is the
// plan the offline renderer (tool/mix_render) and the phone render.
//
// TIME AXIS. Mix time 0 is the takeover: the outgoing song at [takeoverMs] and the
// incoming song at [cueMs] are both frame 0 of the render. Every envelope is in mix
// milliseconds.
//
// ENVELOPE. At most 64 points [tMs, value, curve]. Times strictly increase. The curve of
// point i describes the segment that ENDS at point i: linear, or exp (geometric:
// v0 * (v1 / v0) ^ u, so both values must be > 0). Before the first point the value is
// the first point's, after the last it is held. An empty envelope is "not used":
// outGain = 1, inGain = 0, shelves 0 dB, rate 1.
//
// The renderer enforces a minimum ramp of 5 ms between different values; [validate]
// reports a plan that asks for less, because only a buggy planner would.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// G gapless (no overlap), B beat-matched blend, F filter blend, S phrase segue (a short
/// overlap on the beat, for a hard ending or a short song), X smart crossfade.
enum MixType {
  gapless('G'),
  beat('B'),
  filter('F'),
  segue('S'),
  crossfade('X');

  const MixType(this.code);
  final String code;

  static MixType? fromCode(Object? code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

enum MixCurve {
  linear,
  exp;

  static MixCurve? fromName(Object? name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

@immutable
class MixPoint {
  const MixPoint(this.tMs, this.value, [this.curve = MixCurve.linear]);

  final double tMs;
  final double value;

  /// How the value gets here from the previous point.
  final MixCurve curve;

  List<Object> toJson() => <Object>[tMs, value, curve.name];

  @override
  bool operator ==(Object other) =>
      other is MixPoint &&
      other.tMs == tMs &&
      other.value == value &&
      other.curve == curve;

  @override
  int get hashCode => Object.hash(tMs, value, curve);

  @override
  String toString() => '($tMs, $value${curve == MixCurve.exp ? ', exp' : ''})';
}

@immutable
class MixEnvelope {
  const MixEnvelope([this.points = const <MixPoint>[]]);

  static const MixEnvelope empty = MixEnvelope();

  final List<MixPoint> points;

  bool get isEmpty => points.isEmpty;
  bool get isNotEmpty => points.isNotEmpty;

  /// Time of the last point, 0 when empty.
  double get endMs => points.isEmpty ? 0 : points.last.tMs;

  /// The envelope at [tMs] - the same function the renderer evaluates per sample.
  double valueAt(double tMs, {double whenEmpty = 0}) {
    if (points.isEmpty) return whenEmpty;
    if (tMs <= points.first.tMs) return points.first.value;
    if (tMs >= points.last.tMs) return points.last.value;
    var i = 1;
    while (points[i].tMs < tMs) {
      i++;
    }
    final a = points[i - 1];
    final b = points[i];
    final u = (tMs - a.tMs) / (b.tMs - a.tMs);
    if (b.curve == MixCurve.exp && a.value > 0 && b.value > 0) {
      return a.value * math.pow(b.value / a.value, u);
    }
    return a.value + (b.value - a.value) * u;
  }

  /// The exact integral of [valueAt] from 0 to [tMs] (ms of song for a rate envelope over [tMs] ms of mix).
  double integralTo(double tMs, {double whenEmpty = 0}) {
    if (tMs <= 0) return 0;
    if (points.isEmpty) return whenEmpty * tMs;
    var sum = points.first.value * math.min(tMs, points.first.tMs);
    for (var i = 1; i < points.length && tMs > points[i - 1].tMs; i++) {
      final a = points[i - 1];
      final b = points[i];
      final d = math.min(tMs, b.tMs) - a.tMs;
      final u = d / (b.tMs - a.tMs);
      final exp = b.curve == MixCurve.exp && a.value > 0 && b.value > 0 && a.value != b.value;
      if (exp) {
        final k = math.log(b.value / a.value);
        sum += a.value * (b.tMs - a.tMs) * (math.exp(k * u) - 1) / k;
      } else {
        sum += (a.value + (b.value - a.value) * u / 2) * d;
      }
    }
    return sum + points.last.value * math.max(0.0, tMs - points.last.tMs);
  }

  List<List<Object>> toJson() => [for (final p in points) p.toJson()];

  static MixEnvelope fromJson(Object? raw, String name) {
    if (raw == null) return empty;
    if (raw is! List) {
      throw FormatException('mix plan: $name is not a list');
    }
    final points = <MixPoint>[];
    for (final p in raw) {
      if (p is! List || p.length < 2 || p[0] is! num || p[1] is! num) {
        throw FormatException('mix plan: $name point is not [tMs, value, curve]');
      }
      var curve = MixCurve.linear;
      if (p.length >= 3) {
        final c = MixCurve.fromName(p[2]);
        if (c == null) {
          throw FormatException('mix plan: $name has unknown curve ${p[2]}');
        }
        curve = c;
      }
      points.add(MixPoint((p[0] as num).toDouble(), (p[1] as num).toDouble(), curve));
    }
    return MixEnvelope(List<MixPoint>.unmodifiable(points));
  }

  @override
  bool operator ==(Object other) =>
      other is MixEnvelope && listEquals(other.points, points);

  @override
  int get hashCode => Object.hashAll(points);

  @override
  String toString() => points.toString();
}

@immutable
class MixPlan {
  const MixPlan({
    required this.id,
    required this.type,
    required this.outId,
    required this.inId,
    required this.takeoverMs,
    required this.cueMs,
    this.inFile = '',
    this.outEndMs,
    this.levelDb = 0,
    this.limiterCeilingDb = defaultLimiterCeilingDb,
    this.handoffMs = 0,
    this.outGain = MixEnvelope.empty,
    this.inGain = MixEnvelope.empty,
    this.outLowDb = MixEnvelope.empty,
    this.inLowDb = MixEnvelope.empty,
    this.outLpHz = MixEnvelope.empty,
    this.outHpHz = MixEnvelope.empty,
    this.inHpHz = MixEnvelope.empty,
    this.inRate = MixEnvelope.empty,
    this.outMidDb = MixEnvelope.empty,
    this.inMidDb = MixEnvelope.empty,
    this.outHighDb = MixEnvelope.empty,
    this.inHighDb = MixEnvelope.empty,
    this.outRate = MixEnvelope.empty,
    this.outEcho = MixEnvelope.empty,
    this.outWidth = MixEnvelope.empty,
    this.echoMs = 0,
    this.echoFeedback = defaultEchoFeedback,
  });

  static const int version = 1;
  static const int maxPoints = 64;
  static const double minRampMs = 5;
  static const double maxTimeMs = 600000;
  static const double defaultLimiterCeilingDb = -1.0;
  static const double defaultEchoFeedback = 0.45;
  static const double minEchoMs = 60;
  static const double maxEchoMs = 2000;

  final String id;
  final MixType type;
  final String outId;
  final String inId;

  /// The incoming song's file (the native side decodes the region from it).
  final String inFile;

  /// Position in the OUTGOING song at which the render takes over: mix time 0.
  final int takeoverMs;

  /// Position in the outgoing song at which it has been faded out (the A clip end),
  /// null when the plan does not clip it.
  final int? outEndMs;

  /// Position in the INCOMING song at mix time 0.
  final int cueMs;

  /// Static gain on the incoming song for the whole mix, dB. The inGain envelope carries
  /// the release back to unity, so the product ends at 0 dB.
  final double levelDb;

  final double limiterCeilingDb;

  /// Mix time at which the UI hands the session over to the incoming song.
  final int handoffMs;

  final MixEnvelope outGain;
  final MixEnvelope inGain;
  final MixEnvelope outLowDb;
  final MixEnvelope inLowDb;
  final MixEnvelope outLpHz;
  final MixEnvelope outHpHz;
  final MixEnvelope inHpHz;

  /// Speed multiplier of the incoming song: it advances inRate ms per mix ms.
  final MixEnvelope inRate;

  /// The three-band EQ's other two bands (the low one is [outLowDb] / [inLowDb]), dB: a broad
  /// peak at 1 kHz (about 250 Hz to 3.5 kHz) and a high shelf at 3.5 kHz.
  final MixEnvelope outMidDb;
  final MixEnvelope inMidDb;
  final MixEnvelope outHighDb;
  final MixEnvelope inHighDb;

  /// Speed multiplier of the OUTGOING song: it advances outRate ms per mix ms. It must start at
  /// 1.0 (the song is already playing when the renderer takes over).
  final MixEnvelope outRate;

  /// How much of the outgoing song (after its EQ, BEFORE outGain) is sent into a feedback delay of
  /// [echoMs], 0..1. The repeats are high-passed and are not touched by outGain, so they
  /// ring on after the song itself is gone; the plan must leave them time to die away (its last
  /// point, value 0, sits at the end of the tail). Needs [echoMs] > 0.
  final MixEnvelope outEcho;

  /// Stereo width of the outgoing song: the gain of its side signal (L-R), 1 = as recorded, 0 =
  /// centre only. A lead vocal sits in the centre, so a narrowed, bass-less outgoing song leaves
  /// mostly its voice over the incoming one.
  final MixEnvelope outWidth;

  /// Delay time of the echo, ms (a musical fraction of the beat), 0 = no echo.
  final double echoMs;

  /// Share of each repeat fed back into the delay, 0..0.9.
  final double echoFeedback;

  Iterable<MapEntry<String, MixEnvelope>> get _envelopes => <MapEntry<String, MixEnvelope>>[
        MapEntry('outGain', outGain),
        MapEntry('inGain', inGain),
        MapEntry('outLowDb', outLowDb),
        MapEntry('inLowDb', inLowDb),
        MapEntry('outLpHz', outLpHz),
        MapEntry('outHpHz', outHpHz),
        MapEntry('inHpHz', inHpHz),
        MapEntry('inRate', inRate),
        MapEntry('outMidDb', outMidDb),
        MapEntry('inMidDb', inMidDb),
        MapEntry('outHighDb', outHighDb),
        MapEntry('inHighDb', inHighDb),
        MapEntry('outRate', outRate),
        MapEntry('outEcho', outEcho),
        MapEntry('outWidth', outWidth),
      ];

  /// Length of the render, ms: the last envelope point of any envelope, exact (the renderer
  /// produces round(mixEndMs * rate / 1000) frames). 0 for a gapless plan.
  double get mixEndMs {
    var end = 0.0;
    for (final e in _envelopes) {
      end = math.max(end, e.value.endMs);
    }
    return end;
  }

  /// [mixEndMs] rounded to whole milliseconds.
  int get mixMs => mixEndMs.round();

  /// Everything wrong with this plan, empty when it is valid. The C++ side applies the same
  /// ranges and orderings (and rejects what this rejects).
  List<String> validate() {
    final problems = <String>[];
    if (takeoverMs < 0) problems.add('takeoverMs < 0');
    if (cueMs < 0) problems.add('cueMs < 0');
    if (handoffMs < 0) problems.add('handoffMs < 0');
    if (levelDb < -24 || levelDb > 12 || levelDb.isNaN) {
      problems.add('levelDb outside -24..12');
    }
    if (limiterCeilingDb < -12 || limiterCeilingDb > 0 || limiterCeilingDb.isNaN) {
      problems.add('limiterCeilingDb outside -12..0');
    }
    void check(String name, MixEnvelope e, double lo, double hi) {
      final p = e.points;
      if (p.length > maxPoints) {
        problems.add('$name has ${p.length} points (max $maxPoints)');
      }
      for (var i = 0; i < p.length; i++) {
        final pt = p[i];
        if (pt.tMs.isNaN || pt.value.isNaN || pt.tMs.isInfinite || pt.value.isInfinite) {
          problems.add('$name[$i] is not finite');
          continue;
        }
        if (pt.tMs < 0 || pt.tMs > maxTimeMs) {
          problems.add('$name[$i] time ${pt.tMs} outside 0..$maxTimeMs');
        }
        if (pt.value < lo || pt.value > hi) {
          problems.add('$name[$i] value ${pt.value} outside $lo..$hi');
        }
        if (i > 0) {
          final prev = p[i - 1];
          if (pt.tMs <= prev.tMs) {
            problems.add('$name times are not strictly increasing at $i');
          } else if (pt.value != prev.value && pt.tMs - prev.tMs < minRampMs) {
            problems.add('$name[$i] ramps in under ${minRampMs}ms');
          }
          if (pt.curve == MixCurve.exp && !(pt.value > 0 && prev.value > 0)) {
            problems.add('$name[$i] exp curve needs both values > 0');
          }
        }
      }
    }

    check('outGain', outGain, 0, 4);
    check('inGain', inGain, 0, 4);
    check('outLowDb', outLowDb, -36, 12);
    check('inLowDb', inLowDb, -36, 12);
    check('outLpHz', outLpHz, 20, 20000);
    check('outHpHz', outHpHz, 20, 20000);
    check('inHpHz', inHpHz, 20, 20000);
    check('inRate', inRate, 0.5, 2.0);
    check('outMidDb', outMidDb, -24, 12);
    check('inMidDb', inMidDb, -24, 12);
    check('outHighDb', outHighDb, -36, 12);
    check('inHighDb', inHighDb, -36, 12);
    check('outRate', outRate, 0.5, 2.0);
    check('outEcho', outEcho, 0, 1);
    check('outWidth', outWidth, 0, 1);
    if (outRate.isNotEmpty && (outRate.points.first.value - 1).abs() > 1e-6) {
      problems.add('outRate must start at 1');
    }
    if (echoMs.isNaN || (echoMs != 0 && (echoMs < minEchoMs || echoMs > maxEchoMs))) {
      problems.add('echoMs outside $minEchoMs..$maxEchoMs');
    }
    if (outEcho.isNotEmpty && echoMs == 0) problems.add('outEcho needs echoMs');
    if (echoFeedback.isNaN || echoFeedback < 0 || echoFeedback > 0.9) {
      problems.add('echoFeedback outside 0..0.9');
    }
    return problems;
  }

  bool get isValid => validate().isEmpty;

  Map<String, Object?> toJson() {
    final env = <String, Object?>{
      for (final e in _envelopes)
        if (e.value.isNotEmpty) e.key: e.value.toJson(),
    };
    return <String, Object?>{
      'v': version,
      'id': id,
      'type': type.code,
      'outId': outId,
      'inId': inId,
      'inFile': inFile,
      'takeoverMs': takeoverMs,
      'outEndMs': outEndMs,
      'cueMs': cueMs,
      'levelDb': levelDb,
      'limiterCeilingDb': limiterCeilingDb,
      'handoffMs': handoffMs,
      if (echoMs != 0) 'echoMs': echoMs,
      if (echoMs != 0) 'echoFeedback': echoFeedback,
      'env': env,
    };
  }

  String encode() => jsonEncode(toJson());

  /// Throws [FormatException] for JSON that is not a plan; a plan that parses but is
  /// invalid is returned as is (call [validate]).
  factory MixPlan.fromJson(Map<String, Object?> m) {
    final type = MixType.fromCode(m['type']);
    if (type == null) {
      throw FormatException('mix plan: unknown type ${m['type']}');
    }
    int intOf(String key, {bool required = false}) {
      final v = m[key];
      if (v is num) return v.round();
      if (required) throw FormatException('mix plan: missing $key');
      return 0;
    }

    final env = m['env'];
    if (env != null && env is! Map) {
      throw const FormatException('mix plan: env is not an object');
    }
    final e = (env as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
    return MixPlan(
      id: (m['id'] as String?) ?? '',
      type: type,
      outId: (m['outId'] as String?) ?? '',
      inId: (m['inId'] as String?) ?? '',
      inFile: (m['inFile'] as String?) ?? '',
      takeoverMs: intOf('takeoverMs', required: true),
      outEndMs: m['outEndMs'] is num ? (m['outEndMs'] as num).round() : null,
      cueMs: intOf('cueMs', required: true),
      levelDb: (m['levelDb'] as num?)?.toDouble() ?? 0,
      limiterCeilingDb:
          (m['limiterCeilingDb'] as num?)?.toDouble() ?? defaultLimiterCeilingDb,
      handoffMs: intOf('handoffMs'),
      outGain: MixEnvelope.fromJson(e['outGain'], 'outGain'),
      inGain: MixEnvelope.fromJson(e['inGain'], 'inGain'),
      outLowDb: MixEnvelope.fromJson(e['outLowDb'], 'outLowDb'),
      inLowDb: MixEnvelope.fromJson(e['inLowDb'], 'inLowDb'),
      outLpHz: MixEnvelope.fromJson(e['outLpHz'], 'outLpHz'),
      outHpHz: MixEnvelope.fromJson(e['outHpHz'], 'outHpHz'),
      inHpHz: MixEnvelope.fromJson(e['inHpHz'], 'inHpHz'),
      inRate: MixEnvelope.fromJson(e['inRate'], 'inRate'),
      outMidDb: MixEnvelope.fromJson(e['outMidDb'], 'outMidDb'),
      inMidDb: MixEnvelope.fromJson(e['inMidDb'], 'inMidDb'),
      outHighDb: MixEnvelope.fromJson(e['outHighDb'], 'outHighDb'),
      inHighDb: MixEnvelope.fromJson(e['inHighDb'], 'inHighDb'),
      outRate: MixEnvelope.fromJson(e['outRate'], 'outRate'),
      outEcho: MixEnvelope.fromJson(e['outEcho'], 'outEcho'),
      outWidth: MixEnvelope.fromJson(e['outWidth'], 'outWidth'),
      echoMs: (m['echoMs'] as num?)?.toDouble() ?? 0,
      echoFeedback: (m['echoFeedback'] as num?)?.toDouble() ?? defaultEchoFeedback,
    );
  }

  /// A plan from its JSON text, or null when it is not valid JSON, not a plan, or invalid.
  static MixPlan? decode(String source) {
    try {
      final raw = jsonDecode(source);
      if (raw is! Map) return null;
      final plan = MixPlan.fromJson(raw.cast<String, Object?>());
      return plan.isValid ? plan : null;
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) => other is MixPlan && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() =>
      'MixPlan(${type.code} $outId -> $inId, takeover=${takeoverMs}ms cue=${cueMs}ms '
      'mix=${mixMs}ms level=${levelDb}dB)';
}
