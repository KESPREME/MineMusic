import 'dart:math' as math;

import '../tokens/m3_corners.dart';

/// Paint geometry in physical coordinates. Values change on the next update.
final class M3GroupItem {
  M3GroupItem._(this._slot, this._minimum, this._rest);

  final double _slot;
  final double _minimum;
  final double _rest;
  double _share = 0;
  double _load = 0;

  double left = 0;
  double width = 0;
  double centerX = 0;
  double contentScale = 1;
  double topLeft = 0;
  double topRight = 0;
  double bottomLeft = 0;
  double bottomRight = 0;
}

/// Each press requests width * ratio * progress / neighbour count per side.
/// Each donor's load is total requests / spare width, including its own recoil.
/// A smooth cap on the loads limits both halves equally. Boundary i moves by
/// share[i] - share[i+1], so all internal transfers cancel in the total.
final class M3GroupGeometry {
  M3GroupGeometry({
    required List<double> slotWidths,
    required List<double> minContentWidths,
    required this.gap,
    required this.height,
    List<double>? restRadii,
    this.pressedRadius = M3Corners.extraSmall,
    this.expandedRatio = .15,
    this.ratios,
    this.connected = false,
    this.rtl = false,
  })  : assert(slotWidths.length == minContentWidths.length),
        assert(restRadii == null || restRadii.length == slotWidths.length),
        assert(gap >= 0 && height >= 0 && expandedRatio >= 0),
        _items = List.generate(slotWidths.length, (i) {
          final width = slotWidths[i];
          final minimum = minContentWidths[i];
          assert(minimum >= 0 && minimum <= width);
          return M3GroupItem._(
            width,
            minimum,
            restRadii?[i] ?? M3Corners.small,
          );
        }, growable: false),
        totalWidth = slotWidths.fold<double>(0, (x, w) => x + w) +
            gap * math.max(0, slotWidths.length - 1);

  final double gap;
  final double height;
  final double pressedRadius;
  final double expandedRatio;

  /// Where a button has its own in place of [expandedRatio].
  final List<double?>? ratios;
  final bool connected;
  final bool rtl;
  final double totalWidth;
  final List<M3GroupItem> _items;

  /// Inputs and the reused result stay in logical order, even in RTL.
  List<M3GroupItem> update({
    required List<double> pressed,
    required List<double> selected,
  }) {
    final n = _items.length;
    assert(pressed.length == n && selected.length == n);
    for (var i = 0; i < n; i++) {
      final item = _items[i];
      final request = item._slot * (ratios?[i] ?? expandedRatio) * pressed[i];
      item._share = n == 1 ? 0 : (i == 0 || i == n - 1 ? request : request / 2);
      item._load = math.max(0.0, -request);
    }
    for (var i = 0; i < n; i++) {
      final item = _items[i];
      if (i > 0) item._load += math.max(0.0, _items[i - 1]._share);
      if (i + 1 < n) item._load += math.max(0.0, _items[i + 1]._share);
      // A full slot yields infinite load and therefore zero gain.
      if (item._load > 0) item._load /= item._slot - item._minimum;
    }
    for (var i = 0; i < n; i++) {
      final item = _items[i];
      if (item._share == 0) continue;
      final load = item._share < 0
          ? item._load
          : _combinedLoad(
              i > 0 ? _items[i - 1]._load : 0,
              i + 1 < n ? _items[i + 1]._load : 0,
            );
      item._share *= _gain(load);
    }

    var prefix = 0.0;
    var shift = 0.0;
    for (var i = 0; i < n; i++) {
      final item = _items[i];
      final next = i + 1 < n ? item._share - _items[i + 1]._share : 0.0;
      final start = prefix + i * gap + shift;
      prefix += item._slot;
      final end = prefix + i * gap + next;
      item.left = rtl ? totalWidth - end : start;
      item.width = math.max(item._minimum, item._slot + (next - shift));
      shift = next;
      item.centerX = item.left + item.width / 2;
      item.contentScale = item.width < item._slot ? item.width / item._slot : 1;

      final full = math.min(item.width, height) / 2;
      final rest = connected ? M3Corners.small : item._rest;
      final radius = rest + (pressedRadius - rest) * pressed[i];
      final inner = (radius + (full - radius) * selected[i]).clamp(0.0, full);
      final leading = connected && i == 0 ? full : inner;
      final trailing = connected && i == n - 1 ? full : inner;
      item.topLeft = item.bottomLeft = rtl ? trailing : leading;
      item.topRight = item.bottomRight = rtl ? leading : trailing;
    }
    return _items;
  }

  // The eighth norm bounds both loads without a kink when the tighter side changes.
  static double _combinedLoad(double a, double b) {
    final high = math.max(a, b);
    if (high == 0 || high.isInfinite) return high;
    final ratio = math.min(a, b) / high;
    final square = ratio * ratio;
    final fourth = square * square;
    return high * math.sqrt(math.sqrt(math.sqrt(1 + fourth * fourth)));
  }

  // Join the linear and saturated responses with matching slopes at both ends.
  static double _gain(double load) {
    if (load <= .9) return 1;
    if (load >= 1.1) return 1 / load;
    final excess = load - .9;
    return 1 - excess * excess / (.4 * load);
  }
}
