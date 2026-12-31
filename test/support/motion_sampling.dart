import 'package:flutter_test/flutter_test.dart';

/// Frame-by-frame sampling of an animated value, for tests that pin the SHAPE of
/// a motion (does it pass its target, does it ring) and not only its end state.
///
/// Usage: change the widget's inputs, `await tester.pump()` once (that frame
/// starts the animation clock at zero), then [sampleOver] the whole duration.

/// [read]'s value now, then after each [step] of fake time until [total] has
/// elapsed. The last sample is taken at exactly [total].
Future<List<double>> sampleOver(
  WidgetTester tester,
  Duration total,
  double Function() read, {
  Duration step = const Duration(milliseconds: 8),
}) async {
  final out = <double>[read()];
  var elapsed = Duration.zero;
  while (elapsed < total) {
    final next = elapsed + step > total ? total - elapsed : step;
    await tester.pump(next);
    elapsed += next;
    out.add(read());
  }
  return out;
}

/// The samples are a monotonic move from [from] to [to]: they start at [from],
/// never pass [to] (nor go back behind [from]), only ever move toward [to], are
/// still short of it half way, and sit on it at the end.
void expectMonotonic(
  List<double> s, {
  required double from,
  required double to,
  double eps = 1e-6,
}) {
  final dir = (to - from).sign;
  expect(s.first, closeTo(from, eps), reason: 'starts from where it was');
  expect(s.last, closeTo(to, eps), reason: 'lands on the target at the end of its duration');
  final lo = from < to ? from : to;
  final hi = from < to ? to : from;
  for (var i = 0; i < s.length; i++) {
    expect(s[i], inInclusiveRange(lo - eps, hi + eps),
        reason: 'sample $i = ${s[i]} left [$lo, $hi]: it overshoots its target');
    if (i > 0) {
      expect((s[i] - s[i - 1]) * dir, greaterThanOrEqualTo(-eps),
          reason: 'sample $i moved away from the target');
    }
  }
  final mid = s[s.length ~/ 2];
  expect((mid - to).abs(), greaterThan(0.01 * (to - from).abs()),
      reason: 'it is already on the target half way through its duration');
}

/// A move from [from] to [to] that passes [to] exactly once, by at most
/// [maxFraction] of the distance travelled, then comes back and stays: no
/// second swing.
void expectSingleSmallOvershoot(
  List<double> s, {
  required double from,
  required double to,
  required double maxFraction,
  double eps = 1e-6,
}) {
  final span = (to - from).abs();
  final dir = (to - from).sign;
  expect(s.first, closeTo(from, eps));
  expect(s.last, closeTo(to, eps));

  // Distance past the target, signed so that "past" is positive.
  final past = [for (final v in s) (v - to) * dir];
  var peak = 0;
  for (var i = 1; i < past.length; i++) {
    if (past[i] > past[peak]) peak = i;
  }
  expect(past[peak], greaterThan(0.01 * span),
      reason: 'a kept feedback overshoot has to be visible');
  expect(past[peak], lessThanOrEqualTo(maxFraction * span),
      reason: 'peak ${past[peak] / span} of the travel exceeds $maxFraction');

  // Up to the peak it only climbs; after the peak it only falls back and never
  // goes behind the target (that would be a second swing).
  for (var i = 1; i <= peak; i++) {
    expect(s[i] * dir, greaterThanOrEqualTo(s[i - 1] * dir - eps),
        reason: 'wobbled on the way to the peak at sample $i');
  }
  for (var i = peak + 1; i < s.length; i++) {
    expect(s[i] * dir, lessThanOrEqualTo(s[i - 1] * dir + eps),
        reason: 'swung again after the peak at sample $i');
    expect(past[i], greaterThanOrEqualTo(-eps),
        reason: 'went behind the target after the peak at sample $i');
  }
}
