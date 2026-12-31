/// Fine seeking, for both themes' seek bars: the further a dragging finger is
/// from the bar, above it or below, the slower the thumb follows.
enum SeekSpeed {
  full(from: 0, rate: 1, label: null),
  half(from: 60, rate: 1 / 2, label: 'Half speed'),
  quarter(from: 120, rate: 1 / 4, label: 'Quarter speed'),
  fine(from: 200, rate: 1 / 8, label: 'Fine');

  const SeekSpeed({
    required this.from,
    required this.rate,
    required this.label,
  });

  /// From how far off the bar, dp.
  final double from;

  /// Thumb travel for each dp of finger travel.
  final double rate;

  /// What the player says while in it. Nothing at full speed.
  final String? label;

  static SeekSpeed at(double away) =>
      values.lastWhere((speed) => away >= speed.from);
}

/// A seek drag as a place on the bar, 0 to 1. Only the finger's movement counts,
/// so a change of speed goes on from where the thumb is. At full speed all the
/// way that is the place under the finger.
class FineScrub {
  /// [x] is the finger along the bar's run, which is [run] long; it grows the
  /// way the song does.
  FineScrub(this._x, double run) : _raw = _x / run;

  double _x;

  /// Not held to the ends: at full speed the thumb stays at an end until the
  /// finger is back.
  double _raw;

  SeekSpeed speed = SeekSpeed.full;

  double get fraction => _raw.clamp(0.0, 1.0);

  /// The finger moved to [x], [away] dp off the bar. True if the speed changed.
  bool move(double x, double away, double run) {
    final next = SeekSpeed.at(away.abs());
    final changed = next != speed;
    // What ran past an end at one speed is not walked back at another.
    if (changed) _raw = fraction;
    speed = next;
    _raw += (x - _x) / run * next.rate;
    _x = x;
    return changed;
  }
}
