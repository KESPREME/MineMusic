import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// What the mini player and the open player have in common. Each travels
/// between its two places while the player opens and closes. The strip is the
/// mini player as a whole, which grows into the page.
enum M3FlightPart { strip, cover }

enum M3FlightEnd { mini, player }

/// Knows where the parts are on screen. The two ends sit in different subtrees,
/// so each reports itself and the overlay reads the places from the last
/// layout. Nothing here rebuilds anything.
class M3Flight extends ChangeNotifier {
  M3Flight._();

  static final M3Flight instance = M3Flight._();

  final Map<(M3FlightEnd, M3FlightPart), _M3FlightAnchorState> _anchors = {};
  bool _flying = false;

  /// Copies are travelling: the real parts are not painted.
  bool get flying => _flying;

  set flying(bool value) {
    if (_flying == value) return;
    _flying = value;
    notifyListeners();
  }

  /// How far the foot of the growing player has pushed the bar under it out of
  /// the screen: it is moved, not cut through.
  final ValueNotifier<double> sink = ValueNotifier(0);

  /// Null while that end is not on screen.
  M3FlightAnchor? anchor(M3FlightEnd end, M3FlightPart part) =>
      _anchors[(end, part)]?.widget;

  /// In global coordinates, through every transform above it.
  Rect? rect(M3FlightEnd end, M3FlightPart part) {
    final state = _anchors[(end, part)];
    final box = state != null && state.mounted
        ? state.context.findRenderObject()
        : null;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(box.getTransformTo(null),
        state!.widget.bounds?.call(box.size) ?? Offset.zero & box.size);
  }
}

/// Around the travelling copy of the strip: how far the cover, which grows
/// towards them, pushes the names aside.
class M3FlightAside extends InheritedWidget {
  const M3FlightAside({super.key, required this.by, required super.child});

  final double by;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<M3FlightAside>()?.by ?? 0;

  @override
  bool updateShouldNotify(M3FlightAside old) => by != old.by;
}

/// Marks [child] as one end of a part's trip. The last one built for an end
/// counts; it hands over when it leaves the tree.
class M3FlightAnchor extends StatefulWidget {
  const M3FlightAnchor({
    super.key,
    required this.end,
    required this.part,
    this.shape,
    this.bounds,
    this.copy,
    required this.child,
  });

  final M3FlightEnd end;
  final M3FlightPart part;

  /// The outline of a cover as it is shown now; of the strip only while it is
  /// the folded badge.
  final ShapeBorder? shape;

  /// The part of [child] that counts, when not all of it does.
  final Rect Function(Size size)? bounds;

  /// What travels in place of [child]. For a cover the bare picture, not
  /// clipped, to fill any size, from the same cache entry; for the strip the
  /// strip without its cover.
  final WidgetBuilder? copy;

  final Widget child;

  @override
  State<M3FlightAnchor> createState() => _M3FlightAnchorState();
}

class _M3FlightAnchorState extends State<M3FlightAnchor> {
  void _enter() =>
      M3Flight.instance._anchors[(widget.end, widget.part)] = this;

  void _leave(M3FlightAnchor from) {
    final key = (from.end, from.part);
    if (identical(M3Flight.instance._anchors[key], this)) {
      M3Flight.instance._anchors.remove(key);
    }
  }

  @override
  void initState() {
    super.initState();
    _enter();
  }

  @override
  void didUpdateWidget(M3FlightAnchor old) {
    super.didUpdateWidget(old);
    if (old.end != widget.end || old.part != widget.part) _leave(old);
    _enter();
  }

  @override
  void dispose() {
    _leave(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _FlightGate(child: widget.child);
}

/// Keeps its place but paints nothing while the copies travel.
class _FlightGate extends SingleChildRenderObjectWidget {
  const _FlightGate({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFlightGate();
}

class _RenderFlightGate extends RenderProxyBox {
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    M3Flight.instance.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    M3Flight.instance.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!M3Flight.instance.flying) super.paint(context, offset);
  }
}
