import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../design/motion/ambient_loop.dart';
import '../motion/m3_spring.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';
import 'm3_tone.dart';

/// Where a row sits in its group, which decides its corners.
enum M3RowPosition {
  first,
  middle,
  last,
  single;

  static M3RowPosition of(int index, int count) => count <= 1
      ? single
      : index == 0
          ? first
          : index == count - 1
              ? last
              : middle;

  bool get top => this == first || this == single;
  bool get bottom => this == last || this == single;
}

/// Space between the rows of a group.
const double kM3RowGap = 2;

const double _outer = M3Corners.largeIncreased;
const double _inner = M3Corners.extraSmall;

/// The corners of a row. All amounts run from 0 to 1 and may run a little past.
///
/// [detached] is a playing or selected row, [swiped] the row under the finger,
/// [above] and [below] how far the neighbour on that side has been pulled out,
/// [pressed] the finger.
BorderRadius m3RowRadius(
  M3RowPosition position, {
  double detached = 0,
  double swiped = 0,
  double above = 0,
  double below = 0,
  double pressed = 0,
}) {
  double corner(bool outer, double neighbour) {
    var r = outer ? _outer : _inner;
    final open = math.max(math.max(detached, swiped), neighbour);
    r += (_outer - r) * open;
    r += (M3Corners.extraLarge - r) * .5 * pressed;
    return math.max(0, r);
  }

  final top = Radius.circular(corner(position.top, above));
  final bottom = Radius.circular(corner(position.bottom, below));
  return BorderRadius.vertical(top: top, bottom: bottom);
}

/// Which row of a group is being swiped, and how far (0 to 1).
typedef _Swipe = ({int index, double amount});

class _RowSlot extends InheritedWidget {
  const _RowSlot({
    required this.index,
    required this.count,
    required this.swipe,
    required super.child,
  });

  final int index;
  final int count;
  final ValueNotifier<_Swipe?> swipe;

  @override
  bool updateShouldNotify(_RowSlot old) =>
      index != old.index || count != old.count || swipe != old.swipe;
}

/// Rows that belong together: [kM3RowGap] apart, round outside, nearly square
/// inside, and neighbours of a swiped row round off to let it go.
///
/// Give rows that can move or leave a key. Long lists use [M3RowGroup.sliver].
class M3RowGroup extends StatefulWidget {
  const M3RowGroup({super.key, required List<Widget> this.children})
      : itemCount = null,
        itemBuilder = null,
        findChildIndexCallback = null;

  /// Builds only the rows on screen.
  const M3RowGroup.sliver({
    super.key,
    required int this.itemCount,
    required IndexedWidgetBuilder this.itemBuilder,
    this.findChildIndexCallback,
  }) : children = null;

  final List<Widget>? children;
  final int? itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  /// As [SliverList.builder]'s, with the key the row was given.
  final int? Function(Key key)? findChildIndexCallback;

  @override
  State<M3RowGroup> createState() => _M3RowGroupState();
}

class _M3RowGroupState extends State<M3RowGroup> {
  final ValueNotifier<_Swipe?> _swipe = ValueNotifier(null);

  @override
  void dispose() {
    _swipe.dispose();
    super.dispose();
  }

  Widget _slot(Widget child, int index, int count) => Padding(
        key: child.key == null ? null : _SlotKey(child.key!),
        padding: EdgeInsets.only(bottom: index == count - 1 ? 0 : kM3RowGap),
        child:
            _RowSlot(index: index, count: count, swipe: _swipe, child: child),
      );

  @override
  Widget build(BuildContext context) {
    final children = widget.children;
    if (children != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed)
            _slot(child, i, children.length),
        ],
      );
    }
    final count = widget.itemCount!;
    final find = widget.findChildIndexCallback;
    return SliverList.builder(
      itemCount: count,
      findChildIndexCallback:
          find == null ? null : (key) => find((key as _SlotKey).value),
      itemBuilder: (context, i) =>
          _slot(widget.itemBuilder!(context, i), i, count),
    );
  }
}

class _SlotKey extends ValueKey<Key> {
  const _SlotKey(super.value);
}

/// What a swipe across a row does.
@immutable
class M3RowAction {
  const M3RowAction({
    required this.icon,
    required this.label,
    required this.onCommit,
    this.removes = false,
  });

  final IconData icon;

  /// Also the name a screen reader offers the action under.
  final String label;
  final VoidCallback onCommit;

  /// The row leaves the list: it flies off and [onCommit] runs once it has
  /// gone. The caller must then drop it.
  final bool removes;
}

/// One song in a list.
///
/// Meant for thousands: only rows on screen exist, and a row makes a spring of
/// its own only once it is swiped or changes state.
class M3TrackRow extends StatefulWidget {
  const M3TrackRow({
    super.key,
    required this.title,
    this.subtitle,
    this.cover,
    this.coverIsPicture = true,
    this.onTap,
    this.onLongPress,
    this.current = false,
    this.playing = false,
    this.selected = false,
    this.explicit = false,
    this.trailing,
    this.dragHandle,
    this.startAction,
    this.endAction,
    this.position,
  });

  final String title;
  final String? subtitle;

  /// The artwork, filling a 48 dp square; a note without one.
  final Widget? cover;

  /// False for a track number: the bars of the playing song replace it instead
  /// of standing over it.
  final bool coverIsPicture;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// The song the player holds.
  final bool current;

  /// Whether that song is sounding, so whether the bars move.
  final bool playing;
  final bool selected;
  final bool explicit;

  /// Such as a menu button. It keeps its own tap.
  final Widget? trailing;

  /// Shown at the end; wrap it in a `ReorderableDragStartListener`.
  final Widget? dragHandle;

  /// Swiping towards the end of the line (right, left in RTL).
  final M3RowAction? startAction;

  /// Swiping towards the start of the line.
  final M3RowAction? endAction;

  /// Only for a row outside an [M3RowGroup], which otherwise decides.
  final M3RowPosition? position;

  @override
  State<M3TrackRow> createState() => _M3TrackRowState();
}

class _M3TrackRowState extends State<M3TrackRow> with TickerProviderStateMixin {
  /// How far to drag before letting go does the action.
  static const double _commitAt = 96;
  static const double _fling = 700;

  /// The share of the finger a row follows where there is nothing to do.
  static const double _deadFollow = .15;

  static final M3Morph _coverMorph =
      M3Morph(M3Shapes.square, M3Shapes.cookie9Sided);

  M3Spring? _shape;
  M3Spring? _currentTint;
  M3Spring? _selectedTint;
  M3Spring? _drag;

  double _raw = 0;
  double _threshold = _commitAt;
  bool _armed = false;

  /// The removal waiting for the row to finish leaving.
  VoidCallback? _leaving;

  _RowSlot? _slot;
  late M3Motion _motion;

  static bool _isDetached(M3TrackRow w) => w.current || w.selected;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    _slot = context.dependOnInheritedWidgetOfExactType<_RowSlot>();
  }

  @override
  void didUpdateWidget(M3TrackRow old) {
    super.didUpdateWidget(old);
    _shape = _follow(_shape, _isDetached(old), _isDetached(widget),
        _motion.spatialDefault, _motion.reduced);
    _currentTint = _follow(_currentTint, old.current, widget.current,
        _motion.effectsDefault, false);
    _selectedTint = _follow(_selectedTint, old.selected, widget.selected,
        _motion.effectsDefault, false);
  }

  M3Spring? _follow(M3Spring? spring, bool was, bool is_,
      SpringDescription description, bool instant) {
    if (was == is_) return spring;
    final s = spring ?? M3Spring(vsync: this, value: was ? 1 : 0);
    if (instant) {
      s.jumpTo(is_ ? 1 : 0);
    } else {
      s.animateTo(is_ ? 1 : 0, description);
    }
    return s;
  }

  @override
  void dispose() {
    _publish(0);
    // Scrolled away while leaving: the removal was still asked for.
    final leaving = _leaving;
    if (leaving != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => leaving());
    }
    _shape?.dispose();
    _currentTint?.dispose();
    _selectedTint?.dispose();
    _drag?.dispose();
    super.dispose();
  }

  int get _sign => Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  M3RowAction? _actionFor(double offset, int sign) =>
      offset * sign > 0 ? widget.startAction : widget.endAction;

  /// Tells the group how far out this row is.
  void _publish(double amount) {
    final slot = _slot;
    if (slot == null) return;
    if (amount > 0) {
      slot.swipe.value = (index: slot.index, amount: amount);
    } else if (slot.swipe.value?.index == slot.index) {
      slot.swipe.value = null;
    }
  }

  double get _swiped =>
      math.min(1, (_drag?.value.abs() ?? 0) / _threshold).toDouble();

  void _onDrag() {
    _publish(_swiped);
    if (_leaving != null && !_drag!.isAnimating) _left();
  }

  void _left() {
    final leaving = _leaving;
    _leaving = null;
    leaving?.call();
    // Still here a frame later: the caller kept the row.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drag?.jumpTo(0);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The system took the finger away, which the drag reports as its end.
  bool _lost = false;

  void _dragStart(DragStartDetails details) {
    _lost = false;
    if (_leaving != null) return;
    if (_drag == null) {
      setState(() {
        _drag = M3Spring(vsync: this, tolerance: M3Spring.pixels)
          ..addListener(_onDrag);
      });
    }
    final width = context.size!.width;
    _threshold = math.min(_commitAt, width * .35);
    _drag!.jumpTo(_drag!.value);
    _raw = _drag!.value;
    _armed = _raw.abs() >= _threshold;
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (_leaving != null || _drag == null) return;
    _raw += details.delta.dx;
    final action = _actionFor(_raw, _sign);
    var offset = _raw;
    if (action == null) {
      offset *= _deadFollow;
    } else if (!action.removes && offset.abs() > _threshold) {
      offset = offset.sign * (_threshold + (offset.abs() - _threshold) * .3);
    }
    final armed = action != null && _raw.abs() >= _threshold;
    if (armed && !_armed) M3Haptics.commit();
    _armed = armed;
    _drag!.jumpTo(offset);
  }

  void _dragEnd(DragEndDetails details) {
    final drag = _drag;
    if (drag == null || _leaving != null) return;
    final velocity = details.velocity.pixelsPerSecond.dx;
    final action = _actionFor(drag.value, _sign);
    final outward = velocity * drag.value.sign;
    final commit = !_lost &&
        action != null &&
        drag.value != 0 &&
        (outward > _fling || (_armed && outward > -_fling));
    if (commit && !_armed) M3Haptics.commit();
    _armed = false;

    if (commit && action.removes) {
      final away = drag.value.sign * context.size!.width;
      _leaving = action.onCommit;
      if (_motion.reduced) {
        drag.jumpTo(away);
      } else {
        drag.animateTo(away, _motion.spatialDefault, velocity: velocity);
        if (!drag.isAnimating && _leaving != null) _left();
      }
      return;
    }
    if (commit) action.onCommit();
    _settle(velocity);
  }

  void _settle([double velocity = 0]) {
    if (_motion.reduced) {
      _drag?.jumpTo(0);
    } else {
      _drag?.animateTo(0, _motion.spatialFast, velocity: velocity);
    }
  }

  BorderRadius _radius(double pressed) {
    final slot = _slot;
    final swipe = slot?.swipe.value;
    double near(int step) =>
        swipe != null && swipe.index == slot!.index + step ? swipe.amount : 0;
    return m3RowRadius(
      widget.position ??
          (slot == null
              ? M3RowPosition.single
              : M3RowPosition.of(slot.index, slot.count)),
      detached: _shape?.value ?? (_isDetached(widget) ? 1 : 0),
      swiped: _swiped,
      above: near(-1),
      below: near(1),
      pressed: pressed,
    );
  }

  Color _fill(ColorScheme scheme) {
    final current = _currentTint?.value ?? (widget.current ? 1.0 : 0.0);
    final selected = _selectedTint?.value ?? (widget.selected ? 1.0 : 0.0);
    return Color.lerp(
      Color.lerp(scheme.surfaceContainer, scheme.primaryContainer, current),
      scheme.secondaryContainer,
      selected,
    )!;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = widget.selected
        ? scheme.onSecondaryContainer
        : widget.current
            ? scheme.onPrimaryContainer
            : scheme.onSurface;
    final repaint = Listenable.merge(
        [_slot?.swipe, _shape, _currentTint, _selectedTint, _drag]);
    final start = widget.startAction, end = widget.endAction;

    final content = _content(context, scheme, ink);
    Widget row = M3Press(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      selected: widget.selected ? true : null,
      stateLayerColor: ink,
      stateLayerShape: (pressed) =>
          RoundedRectangleBorder(borderRadius: _radius(pressed)),
      builder: (context, pressed, states) => CustomPaint(
        painter: _RowPainter(
          radius: () => _radius(pressed),
          color: () => _fill(scheme),
          repaint: repaint,
        ),
        child: content,
      ),
    );

    // The same shape of tree before and after the first swipe, so that the
    // row's state survives it.
    final drag = _drag;
    row = ClipRect(
        // A swiped row leaves at the group's edge, not at the screen's.
        clipBehavior: drag == null ? Clip.none : Clip.hardEdge,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (drag != null)
              Positioned.fill(
                key: const ValueKey('actions'),
                child: ExcludeSemantics(child: _backdrop(scheme, drag)),
              ),
            // Moved by paint only.
            ValueListenableBuilder<double>(
              key: const ValueKey('row'),
              valueListenable: drag ?? const AlwaysStoppedAnimation<double>(0),
              child: row,
              builder: (context, dx, child) =>
                  Transform.translate(offset: Offset(dx, 0), child: child),
            ),
          ],
        ));

    if (start == null && end == null) return row;
    return Listener(
      onPointerCancel: (_) => _lost = true,
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragStart: _dragStart,
        onHorizontalDragUpdate: _dragUpdate,
        onHorizontalDragEnd: _dragEnd,
        onHorizontalDragCancel: _settle,
        child: row,
      ),
    );
  }

  Widget _backdrop(ColorScheme scheme, M3Spring drag) {
    final sign = _sign;
    return ValueListenableBuilder<double>(
      valueListenable: drag,
      builder: (context, offset, _) {
        final action = offset == 0 ? null : _actionFor(offset, sign);
        if (action == null) return const SizedBox.shrink();
        final removes = action.removes;
        return ClipPath(
          clipper: _Revealed(drag),
          child: ColoredBox(
            color: removes ? scheme.errorContainer : scheme.tertiaryContainer,
            child: Align(
              alignment:
                  offset > 0 ? Alignment.centerLeft : Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Icon(action.icon,
                    color: removes
                        ? scheme.onErrorContainer
                        : scheme.onTertiaryContainer),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context, ColorScheme scheme, Color ink) {
    final type = M3Type.of(context);
    final quiet = widget.selected
        ? m3QuietOn(scheme.secondaryContainer, ink)
        : widget.current
            ? m3QuietOn(scheme.primaryContainer, ink)
            : scheme.onSurfaceVariant;
    final actions = {
      for (final a in [widget.startAction, widget.endAction])
        if (a != null) CustomSemanticsAction(label: a.label): a.onCommit,
    };
    return Semantics(
      customSemanticsActions: actions.isEmpty ? null : actions,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Row(
            children: [
              _cover(scheme),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (widget.current
                                    ? type.emphasized
                                    : type.baseline)
                                .bodyLarge!
                                .copyWith(color: ink),
                          ),
                        ),
                        if (widget.explicit) const _Explicit(),
                      ],
                    ),
                    if (widget.subtitle case final subtitle?
                        when subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!.copyWith(color: quiet),
                      ),
                  ],
                ),
              ),
              if (widget.trailing case final trailing?)
                IconTheme.merge(
                    data: IconThemeData(color: quiet), child: trailing),
              if (widget.dragHandle case final handle?)
                ConstrainedBox(
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: IconTheme.merge(
                        data: IconThemeData(color: quiet), child: handle),
                  ),
                ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cover(ColorScheme scheme) {
    final picture = widget.cover != null && widget.coverIsPicture;
    final art = widget.cover ??
        ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Icon(Icons.music_note_rounded, color: scheme.onSurfaceVariant),
        );
    final label = widget.selected
        ? null
        : widget.current
            ? (widget.playing ? 'Playing' : 'Paused')
            : null;
    return Semantics(
      label: label,
      child: SizedBox.square(
        dimension: 48,
        child: ClipPath(
          clipper: _CoverClipper(
            _coverMorph,
            () => _shape?.value ?? (_isDetached(widget) ? 1 : 0),
            _shape,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              art,
              if (widget.selected)
                ColoredBox(
                  color: scheme.primary,
                  child: Icon(Icons.check_rounded, color: scheme.onPrimary),
                )
              else if (widget.current)
                RepaintBoundary(
                  child: M3PlayingBars(
                    playing: widget.playing,
                    color: picture ? scheme.primaryFixed : scheme.onPrimary,
                    // The picture shows through; the placeholder note must not.
                    scrim: picture
                        ? scheme.scrim.withValues(alpha: .5)
                        : scheme.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RowPainter extends CustomPainter {
  _RowPainter({
    required this.radius,
    required this.color,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final BorderRadius Function() radius;
  final Color Function() color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
        radius().toRRect(Offset.zero & size), Paint()..color = color());
  }

  @override
  bool shouldRepaint(_RowPainter old) => true;
}

/// The strip a swiped row has uncovered.
class _Revealed extends CustomClipper<Path> {
  _Revealed(this.offset) : super(reclip: offset);

  final ValueListenable<double> offset;

  @override
  Path getClip(Size size) {
    final dx = offset.value;
    final width = math.max(0.0, dx.abs() - kM3RowGap);
    final rect =
        Rect.fromLTWH(dx > 0 ? 0 : size.width - width, 0, width, size.height);
    return Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(_outer)));
  }

  @override
  bool shouldReclip(_Revealed old) => offset != old.offset;
}

class _CoverClipper extends CustomClipper<Path> {
  _CoverClipper(this.morph, this.t, Listenable? reclip) : super(reclip: reclip);

  final M3Morph morph;
  final double Function() t;

  @override
  Path getClip(Size size) {
    final path = Path();
    morph.writePath(t(), path, Offset.zero & size);
    return path;
  }

  @override
  bool shouldReclip(_CoverClipper old) => true;
}

class _Explicit extends StatelessWidget {
  const _Explicit();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Explicit',
      child: Container(
        margin: const EdgeInsetsDirectional.only(start: 6),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(M3Corners.extraSmall),
        ),
        child: ExcludeSemantics(
          child: Text('E',
              style: M3Type.of(context)
                  .emphasized
                  .labelSmall!
                  .copyWith(color: scheme.onSurfaceVariant)),
        ),
      ),
    );
  }
}

/// Three bars on the shared ambient clock: moving while [playing], standing
/// otherwise and with reduced motion.
class M3PlayingBars extends StatefulWidget {
  const M3PlayingBars({
    super.key,
    required this.playing,
    required this.color,
    required this.scrim,
  });

  final bool playing;
  final Color color;

  /// Painted behind the bars so they read on any cover.
  final Color scrim;

  @override
  State<M3PlayingBars> createState() => _M3PlayingBarsState();
}

class _M3PlayingBarsState extends State<M3PlayingBars>
    with AmbientLoopStateMixin {
  @override
  final AmbientLoop ambientLoop = AmbientLoop(period: AmbientPeriod.equalizer);

  @override
  bool get ambientWanted => widget.playing;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _BarsPainter(ambientLoop, widget.color, widget.scrim),
      );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.loop, this.color, this.scrim) : super(repaint: loop);

  final Animation<double> loop;
  final Color color;
  final Color scrim;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = scrim);
    final paint = Paint()..color = color;
    final width = size.width / 12;
    final tall = size.height * .46;
    final base = size.height / 2 + tall / 2;
    for (var i = 0; i < 3; i++) {
      // Half a sine is one bounce, so a whole loop closes without a jump.
      final h =
          tall * (.3 + .7 * math.sin(math.pi * (loop.value + i * .37)).abs());
      final left = size.width / 2 + (i - 1) * width * 2 - width / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, base - h, width, h),
            Radius.circular(width / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      color != old.color || scrim != old.scrim;
}
