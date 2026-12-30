import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../components/m3_track_row.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';

/// Space at the sides of the list.
const double kM3QueueSide = 16;

/// One stretch of the queue. Every height is known, so that where anything was
/// and where it is now is plain arithmetic, and it can be sprung across.
sealed class M3QueueBlock {
  const M3QueueBlock(this.id);

  final Object id;
}

/// One thing of a fixed height, such as a heading.
class M3QueueBox extends M3QueueBlock {
  const M3QueueBox(super.id, {required this.height, required this.child});

  final double height;
  final Widget child;
}

/// A group of rows of one height, each [kM3RowGap] apart.
class M3QueueRows extends M3QueueBlock {
  const M3QueueRows(
    super.id, {
    required this.keys,
    required this.rowHeight,
    required this.row,
    required this.lifted,
    this.onMove,
  });

  final List<Object> keys;
  final double rowHeight;

  /// [handle] is null where the rows cannot be reordered. [position] is where
  /// the row is seen in its group, for its corners.
  final Widget Function(BuildContext context, int index, Widget? handle,
      M3RowPosition position) row;

  /// The row as it looks in the hand.
  final Widget Function(BuildContext context, int index) lifted;

  /// A row was dropped: it goes from [from] to [to] in the list as it is now.
  final void Function(int from, int to)? onMove;

  double get extent => rowHeight + kM3RowGap;
  bool get reorderable => onMove != null && keys.length > 1;
}

/// A row that left the list from the top and should be seen leaving.
class M3QueueDeparture {
  const M3QueueDeparture(this.key, this.child);

  final Object key;
  final Widget child;
}

/// The lazy list of the queue. Rows that move are sprung from where they were,
/// by paint only; rows can be picked up and put elsewhere in their group.
///
/// At the very top a downward drag is left to whoever is above the list.
class M3QueueList extends StatefulWidget {
  const M3QueueList({
    super.key,
    required this.blocks,
    required this.padding,
    this.fill,
    this.departure,
  });

  final List<M3QueueBlock> blocks;
  final EdgeInsets padding;

  /// Takes what is left of the screen, such as an empty state.
  final Widget? fill;
  final M3QueueDeparture? departure;

  @override
  State<M3QueueList> createState() => _M3QueueListState();
}

class _M3QueueListState extends State<M3QueueList>
    with TickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();

  /// How far each row or box is painted from where it is laid out.
  final Map<Object, M3Spring> _shift = {};

  /// Rows that have just appeared.
  final Map<Object, M3Spring> _enter = {};

  late M3Motion _motion;
  _Held? _held;
  _Ghost? _ghost;
  MultiDragGestureRecognizer? _recognizer;
  int? _taken;

  /// The finger scrolling the list, before and after it starts to move.
  ScrollHoldController? _hold;
  Drag? _scrolling;

  bool _syncing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
  }

  @override
  void dispose() {
    final held = _held;
    // First, so that cancelling the gesture finds nothing to put back.
    _held = null;
    _recognizer?.dispose();
    held?.dispose();
    _ghost?.dispose();
    for (final spring in _shift.values) {
      spring.dispose();
    }
    for (final spring in _enter.values) {
      spring.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  /// Where everything starts, in the list's own coordinates.
  Map<Object, double> _places(M3QueueList list) {
    final places = <Object, double>{};
    var y = list.padding.top;
    for (final block in list.blocks) {
      switch (block) {
        case M3QueueBox():
          places[block.id] = y;
          y += block.height;
        case M3QueueRows():
          for (var i = 0; i < block.keys.length; i++) {
            places[block.keys[i]] = y + i * block.extent;
          }
          if (block.keys.isNotEmpty) {
            y += block.keys.length * block.extent - kM3RowGap;
          }
      }
    }
    places[_end] = y;
    return places;
  }

  static const Object _end = #end;

  M3QueueRows? _rows(Object id) {
    for (final block in widget.blocks) {
      if (block is M3QueueRows && block.id == id) return block;
    }
    return null;
  }

  double? _rowHeight(M3QueueList list) {
    for (final block in list.blocks) {
      if (block is M3QueueRows) return block.rowHeight;
    }
    return null;
  }

  /// Where [key] should be painted, relative to its place.
  double _target(Object key) {
    final held = _held;
    if (held == null || held.settling) return 0;
    final rows = _rows(held.rows);
    if (rows == null) return 0;
    final i = rows.keys.indexOf(key);
    if (i < 0) return 0;
    if (i > held.from && i <= held.to) return -rows.extent;
    if (i < held.from && i >= held.to) return rows.extent;
    return 0;
  }

  M3Spring _spring(Object key) => _shift.putIfAbsent(
      key,
      () => M3Spring(
          vsync: this, value: _target(key), tolerance: M3Spring.pixels));

  void _go(M3Spring spring, double target, [double? velocity]) {
    if (_motion.reduced) {
      spring.jumpTo(target);
    } else {
      spring.animateTo(target, _motion.spatialDefault, velocity: velocity);
    }
  }

  @override
  void didUpdateWidget(M3QueueList old) {
    super.didUpdateWidget(old);
    _syncing = true;
    final before = _places(old);
    final after = _places(widget);
    final resized = _rowHeight(old) != null &&
        _rowHeight(widget) != null &&
        _rowHeight(old) != _rowHeight(widget);

    final held = _held;
    if (held != null) {
      final from = _rows(held.rows)?.keys.indexOf(held.key) ?? -1;
      if (from < 0 || resized) {
        _letGo();
      } else {
        held.from = from;
      }
    }

    final pixels = _scroll.hasClients ? _scroll.position.pixels : 0.0;
    final correction = _keepPlace(before, after);
    final viewport =
        _scroll.hasClients ? _scroll.position.viewportDimension : 0.0;
    // Only what is on or near the screen is worth a spring.
    bool near(double y, double at) =>
        y > at - viewport && y < at + viewport * 2;

    for (final entry in after.entries) {
      final key = entry.key;
      final was = before[key];
      if (key == _end || was == null) continue;
      final delta = was - entry.value + correction;
      if (delta == 0 || key == _held?.key) continue;
      if (!near(was, pixels) && !near(entry.value, pixels + correction)) {
        _shift[key]?.jumpTo(_target(key));
        continue;
      }
      if (resized) continue;
      final spring = _spring(key);
      final velocity = spring.velocity;
      spring.jumpTo(spring.value + delta);
      _go(spring, _target(key), velocity);
    }

    if (!_motion.reduced && !resized) {
      final known = {
        for (final block in old.blocks)
          if (block is M3QueueRows) ...block.keys,
      };
      for (final block in widget.blocks) {
        if (block is! M3QueueRows) continue;
        for (final key in block.keys) {
          if (known.contains(key) || !near(after[key]!, pixels + correction)) {
            continue;
          }
          _enter.remove(key)?.dispose();
          _enter[key] = M3Spring(vsync: this)
            ..animateTo(1, _motion.effectsSlow);
        }
      }
    }

    final departure = widget.departure;
    if (departure != null &&
        !_motion.reduced &&
        before.containsKey(departure.key) &&
        !after.containsKey(departure.key)) {
      _depart(departure, before[departure.key]! - pixels,
          _rowHeight(old) ?? _rowHeight(widget) ?? 0);
    }

    final settling = _held;
    if (settling != null && settling.settling) {
      final slot = after[settling.key]!;
      if (slot != settling.slot) {
        final velocity = settling.settle.velocity;
        settling.settle
            .jumpTo(settling.settle.value + settling.slot - slot + correction);
        settling.slot = slot;
        _go(settling.settle, 0, velocity);
      }
    } else if (settling != null) {
      _aim(after, pixels + correction);
    }

    // Anything still headed for an old place goes to the new one.
    for (final entry in _shift.entries) {
      final target = _target(entry.key);
      if (after.containsKey(entry.key) && entry.value.target != target) {
        _go(entry.value, target);
      }
    }

    _forget(after);
    _syncing = false;
    if (_held?.settling ?? false) _checkSettled();
  }

  /// Scrolled down, the first thing in view stays where it is whatever happens
  /// above it. Returns how far the list was moved for that.
  double _keepPlace(Map<Object, double> before, Map<Object, double> after) {
    if (!_scroll.hasClients) return 0;
    final position = _scroll.position;
    final pixels = position.pixels;
    if (pixels <= position.minScrollExtent + .5) return 0;
    var correction = 0.0;
    final top = pixels + widget.padding.top;
    final held = _held?.key;
    MapEntry<Object, double>? anchor;
    for (final entry in before.entries) {
      if (entry.key == held) continue;
      final stays = after.containsKey(entry.key);
      if (entry.value < top) {
        if (stays) anchor = entry;
        continue;
      }
      // If the first thing in view is leaving, the one above it decides, so
      // that the gap closes from below.
      if (stays) anchor = entry;
      break;
    }
    if (anchor != null) {
      final key = anchor.key;
      Set<Object> above(Map<Object, double> places) =>
          places.keys.takeWhile((k) => k != key).toSet()..remove(held);
      // Only what came or went above counts, not a row dragged across.
      if (!setEquals(above(before), above(after))) {
        correction = after[key]! - anchor.value;
      }
    }
    // Never past either end, or the list would glide back by itself.
    final length = after[_end]! + widget.padding.bottom + _tail;
    final most = widget.fill != null
        ? position.maxScrollExtent
        : (length - position.viewportDimension).clamp(0.0, double.infinity);
    correction = (pixels + correction).clamp(0.0, most) - pixels;
    if (correction != 0) position.correctBy(correction);
    return correction;
  }

  /// Space under the last row.
  static const double _tail = 16;

  void _forget(Map<Object, double> after) {
    final gone = <M3Spring>[];
    _shift.removeWhere((key, spring) {
      if (after.containsKey(key)) return false;
      gone.add(spring);
      return true;
    });
    _enter.removeWhere((key, spring) {
      if (after.containsKey(key) && spring.isAnimating) return false;
      gone.add(spring);
      return true;
    });
    if (gone.isEmpty) return;
    for (final spring in gone) {
      spring.jumpTo(spring.value);
    }
    // Their rows are still in the tree until this build is over.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final spring in gone) {
        spring.dispose();
      }
    });
  }

  // Departures.

  void _depart(M3QueueDeparture departure, double top, double height) {
    _ghost?.dispose();
    final ghost = _Ghost(this, departure.child, top, height);
    void done() {
      if (_syncing || ghost.rise.isAnimating || ghost.fade.isAnimating) return;
      if (!mounted || _ghost != ghost) return;
      setState(() => _ghost = null);
      WidgetsBinding.instance.addPostFrameCallback((_) => ghost.dispose());
    }

    ghost.rise
      ..addListener(done)
      ..animateTo(1, _motion.spatialDefault);
    ghost.fade
      ..addListener(done)
      ..animateTo(1, _motion.effectsDefault);
    _ghost = ghost;
  }

  // Picking a row up.

  void _onDown(PointerDownEvent event, Object rows, Object key,
      BuildContext row, MultiDragGestureRecognizer Function() make) {
    // The handle hears a press before its row does, and keeps it.
    if (event.pointer == _taken || event.buttons != kPrimaryButton) return;
    _taken = event.pointer;
    if (_held != null && !_held!.settling) return;
    _recognizer?.dispose();
    _recognizer = make()
      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
      ..onStart = ((at) => _pickUp(rows, key, row, at))
      ..addPointer(event);
  }

  Drag? _pickUp(Object id, Object key, BuildContext row, Offset at) {
    final rows = _rows(id);
    final from = rows?.keys.indexOf(key) ?? -1;
    if (rows == null || from < 0 || !row.mounted) return null;
    final box = row.findRenderObject()! as RenderBox;
    final view = context.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    final origin = view.localToGlobal(Offset.zero).dy;

    _held?.dispose();
    final held = _Held(
      this,
      rows: id,
      key: key,
      from: from,
      grab: at.dy - top,
      y: top - origin,
    );
    held.settle.addListener(_checkSettled);
    held.lift.addListener(_checkSettled);
    var last = Duration.zero;
    held.scroller = createTicker((elapsed) {
      final seconds = (elapsed - last).inMicroseconds / 1e6;
      last = elapsed;
      _onScrollTick(held, seconds);
    });
    held.resetClock = () => last = Duration.zero;
    M3Haptics.commit();
    setState(() => _held = held);
    if (_motion.reduced) {
      held.lift.jumpTo(1);
    } else {
      held.lift.animateTo(1, _motion.spatialFast);
    }
    return _RowDrag(this, held, at);
  }

  void _moveTo(_Held held, Offset at) {
    if (_held != held || held.settling) return;
    final view = context.findRenderObject()! as RenderBox;
    final origin = view.localToGlobal(Offset.zero);
    held.y.value = (at.dy - held.grab - origin.dy)
        .clamp(-held.height(this), view.size.height);
    _aim(_places(widget), _scroll.position.pixels);
    _autoScroll(held);
  }

  /// Pixels a second the list should move under the held row: the further
  /// past an end of the list, the faster.
  double _edgeSpeed(_Held held) {
    final view = context.findRenderObject()! as RenderBox;
    final position = _scroll.position;
    final top = held.y.value;
    final bottom = top + held.height(this);
    // The covered ends of the list count as past its ends.
    final above = widget.padding.top - top;
    final below = bottom - (view.size.height - widget.padding.bottom);
    if (above > 0 && position.pixels > position.minScrollExtent) {
      return -25 * above.clamp(0, 40);
    }
    if (below > 0 && position.pixels < position.maxScrollExtent) {
      return 25 * below.clamp(0, 40);
    }
    return 0;
  }

  void _autoScroll(_Held held) {
    final ticker = held.scroller!;
    if (_edgeSpeed(held) == 0) {
      ticker.stop();
    } else if (!ticker.isActive) {
      held.resetClock!();
      ticker.start();
    }
  }

  void _onScrollTick(_Held held, double seconds) {
    if (!mounted || _held != held || held.settling) return;
    final speed = _edgeSpeed(held);
    if (speed == 0) {
      held.scroller!.stop();
      return;
    }
    final position = _scroll.position;
    position.jumpTo((position.pixels + speed * seconds)
        .clamp(position.minScrollExtent, position.maxScrollExtent));
    _aim(_places(widget), position.pixels);
  }

  /// Which place the held row is over, and the others make room.
  void _aim(Map<Object, double> places, double pixels) {
    final held = _held!;
    final rows = _rows(held.rows)!;
    final start = places[rows.keys.first]!;
    final middle = pixels + held.y.value + rows.rowHeight / 2;
    final to =
        ((middle - start) / rows.extent).floor().clamp(0, rows.keys.length - 1);
    final moved = to != held.to;
    held.to = to;
    if (!moved) return;
    M3Haptics.step();
    // For the corners. An update of the list builds anyway.
    if (!_syncing) setState(() {});
    final first = (to < held.from ? to : held.from) - 2;
    final last = (to < held.from ? held.from : to) + 2;
    for (var i = 0; i < rows.keys.length; i++) {
      final key = rows.keys[i];
      final spring = i >= first && i <= last && key != held.key
          ? _spring(key)
          : _shift[key];
      if (spring != null) _go(spring, _target(key));
    }
  }

  void _drop(_Held held, double velocity) {
    if (_held != held || held.settling) return;
    final rows = _rows(held.rows);
    if (rows == null) return;
    held.scroller?.stop();
    final places = _places(widget);
    final slot = places[rows.keys.first]! + held.to * rows.extent;
    final pixels = _scroll.position.pixels;
    setState(() {
      held.settling = true;
      held.slot = slot;
    });
    // Not settled until it has been moved and sent off.
    _syncing = true;
    held.settle.jumpTo(held.y.value + pixels - slot);
    if (held.to != held.from) {
      rows.onMove!(held.from, held.to);
    }
    if (_motion.reduced) {
      held.settle.jumpTo(0);
      held.lift.jumpTo(0);
    } else {
      held.settle.animateTo(0, _motion.spatialDefault, velocity: velocity);
      held.lift.animateTo(0, _motion.spatialFast);
    }
    _syncing = false;
    _checkSettled();
  }

  void _checkSettled() {
    final held = _held;
    if (_syncing || held == null || !held.settling) return;
    if (held.settle.isAnimating || held.lift.isAnimating) return;
    if (!mounted) return;
    setState(() => _held = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => held.dispose());
  }

  /// Gives up a drag without moving anything.
  void _letGo() {
    final held = _held;
    if (held == null) return;
    _held = null;
    held.scroller?.stop();
    held.lift.jumpTo(held.lift.value);
    held.settle.jumpTo(held.settle.value);
    if (!_syncing) {
      setState(() {});
      for (final entry in _shift.entries) {
        _go(entry.value, 0);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => held.dispose());
  }

  // Scrolling, by a recogniser of its own: the scroll view's would take a
  // pull at the top too, which belongs to whoever is above the list.

  bool _takes(double dy) {
    if (!_scroll.hasClients) return false;
    final position = _scroll.position;
    if (position.maxScrollExtent <= position.minScrollExtent) return false;
    return dy < 0 || position.pixels > position.minScrollExtent + .5;
  }

  Map<Type, GestureRecognizerFactory> _scrollGestures(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      _ScrollGesture: GestureRecognizerFactoryWithHandlers<_ScrollGesture>(
        () => _ScrollGesture(_takes),
        (r) => r
          ..onDown = (_) {
            if (!_scroll.hasClients) return;
            _hold = _scroll.position.hold(() => _hold = null);
          }
          ..onStart = (details) {
            _scrolling =
                _scroll.position.drag(details, () => _scrolling = null);
          }
          ..onUpdate = (details) {
            _scrolling?.update(details);
          }
          ..onEnd = (details) {
            _scrolling?.end(details);
          }
          ..onCancel = () {
            _hold?.cancel();
            _scrolling?.cancel();
          }
          ..dragStartBehavior = DragStartBehavior.start
          ..velocityTrackerBuilder = behavior.velocityTrackerBuilder(context)
          ..supportedDevices = behavior.dragDevices
          ..gestureSettings = settings,
      ),
    };
  }

  /// A screen reader's scroll.
  void _scrollBy(DragUpdateDetails details) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    position.jumpTo((position.pixels - details.delta.dy)
        .clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(
        event, (_) => _scroll.position.pointerScroll(event.scrollDelta.dy));
  }

  // Building.

  Widget _moved(Object key, {required Widget child, bool hidden = false}) =>
      _Moved(
        repaint: Listenable.merge([_spring(key), _enter[key]]),
        offset: () => Offset(0, _shift[key]?.value ?? 0),
        opacity: () => _enter[key]?.value ?? 1,
        hidden: hidden,
        child: child,
      );

  /// The place [index] is seen in while a row is held over its group.
  int _seenAt(M3QueueRows rows, int index) {
    final held = _held;
    if (held == null || held.settling || held.rows != rows.id) return index;
    if (index == held.from) return held.to;
    if (index > held.from && index <= held.to) return index - 1;
    if (index < held.from && index >= held.to) return index + 1;
    return index;
  }

  Widget _row(BuildContext context, M3QueueRows rows, int index) {
    final key = rows.keys[index];
    return KeyedSubtree(
      key: ValueKey<Object>(key),
      child: _moved(
        key,
        hidden: _held?.key == key,
        child: SizedBox(
          height: rows.rowHeight,
          child: Builder(builder: (row) {
            final handle = rows.reorderable
                ? Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _onDown(e, rows.id, key, row,
                        () => ImmediateMultiDragGestureRecognizer()),
                    child: const SizedBox.square(
                      dimension: kMinInteractiveDimension,
                      child: Icon(Icons.drag_handle_rounded),
                    ),
                  )
                : null;
            final content = rows.row(row, index, handle,
                M3RowPosition.of(_seenAt(rows, index), rows.keys.length));
            if (!rows.reorderable) return content;
            return Listener(
              onPointerDown: (e) => _onDown(e, rows.id, key, row,
                  () => DelayedMultiDragGestureRecognizer()),
              child: content,
            );
          }),
        ),
      ),
    );
  }

  Widget _sliver(M3QueueBlock block) {
    switch (block) {
      case M3QueueBox():
        return SliverToBoxAdapter(
          key: ValueKey<Object>(block.id),
          child: _moved(
            block.id,
            child: Padding(
              padding: EdgeInsets.only(
                left: widget.padding.left,
                right: widget.padding.right,
              ),
              child: SizedBox(height: block.height, child: block.child),
            ),
          ),
        );
      case M3QueueRows():
        return SliverPadding(
          key: ValueKey<Object>(block.id),
          padding: EdgeInsets.only(
            left: kM3QueueSide + widget.padding.left,
            right: kM3QueueSide + widget.padding.right,
          ),
          sliver: M3RowGroup.sliver(
            itemCount: block.keys.length,
            itemBuilder: (context, i) => _row(context, block, i),
            findChildIndexCallback: (key) {
              final i = block.keys.indexOf((key as ValueKey<Object>).value);
              return i < 0 ? null : i;
            },
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final held = _held;
    final ghost = _ghost;
    final left = kM3QueueSide + widget.padding.left;
    final right = kM3QueueSide + widget.padding.right;
    return Listener(
      onPointerSignal: _onSignal,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            semantics: _ScrollSemantics(_scrollBy),
            gestures: _scrollGestures(context),
            child: CustomScrollView(
              controller: _scroll,
              physics: const _NoDrag(),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: widget.padding.top)),
                for (final block in widget.blocks) _sliver(block),
                if (widget.fill case final fill?)
                  SliverFillRemaining(hasScrollBody: false, child: fill),
                SliverToBoxAdapter(
                    child: SizedBox(height: widget.padding.bottom + _tail)),
              ],
            ),
          ),
          // Rows dissolve into the controls instead of being cut off by them.
          Positioned(
            left: 0,
            right: 0,
            bottom: widget.padding.bottom,
            height: 24,
            child: IgnorePointer(child: _dissolve(context)),
          ),
          if (ghost != null)
            Positioned(
              key: const ValueKey('leaving'),
              top: 0,
              left: left,
              right: right,
              height: ghost.height,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: _Moved(
                    repaint: Listenable.merge([ghost.rise, ghost.fade]),
                    offset: () =>
                        Offset(0, ghost.top - ghost.rise.value * ghost.height),
                    opacity: () => 1 - ghost.fade.value,
                    child: ghost.child,
                  ),
                ),
              ),
            ),
          if (held != null)
            if (_rows(held.rows) case final rows?)
              if (rows.keys.contains(held.key))
                Positioned(
                  key: const ValueKey('held'),
                  top: 0,
                  left: left,
                  right: right,
                  height: rows.rowHeight,
                  child: _proxy(context, held, rows),
                ),
        ],
      ),
    );
  }

  static Widget _dissolve(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [surface, surface.withValues(alpha: 0)],
        ),
      ),
    );
  }

  Widget _proxy(BuildContext context, _Held held, M3QueueRows rows) {
    final index = rows.keys.indexOf(held.key);
    final scheme = Theme.of(context).colorScheme;
    final rest = m3RowRadius(M3RowPosition.of(held.origin, rows.keys.length));
    final round = BorderRadius.circular(M3Corners.largeIncreased);
    final content = rows.lifted(context, index);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: _Moved(
          repaint: Listenable.merge([held.y, held.settle, held.lift, _scroll]),
          offset: () => Offset(
              0,
              held.settling
                  ? held.slot - _scroll.position.pixels + held.settle.value
                  : held.y.value),
          scale: () => 1 + .03 * held.lift.value,
          child: ValueListenableBuilder<double>(
            valueListenable: held.lift,
            child: content,
            builder: (context, lift, child) {
              final t = lift.clamp(0.0, 1.0);
              return PhysicalShape(
                clipper: ShapeBorderClipper(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.lerp(rest, round, t)!),
                ),
                clipBehavior: Clip.antiAlias,
                elevation: 6 * t,
                color: scheme.surfaceContainer,
                shadowColor: scheme.shadow,
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ScrollSemantics extends SemanticsGestureDelegate {
  const _ScrollSemantics(this.scrollBy);

  final GestureDragUpdateCallback scrollBy;

  @override
  void assignSemantics(RenderSemanticsGestureHandler renderObject) {
    renderObject.onVerticalDragUpdate = scrollBy;
  }
}

/// Clamping, with no drag recogniser of the scroll view's own.
class _NoDrag extends ClampingScrollPhysics {
  const _NoDrag({super.parent});

  @override
  _NoDrag applyTo(ScrollPhysics? ancestor) =>
      _NoDrag(parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => false;
}

/// A vertical drag that stands back when the list has nowhere to go that way.
class _ScrollGesture extends VerticalDragGestureRecognizer {
  _ScrollGesture(this.takes);

  final bool Function(double dy) takes;

  @override
  bool hasSufficientGlobalDistanceToAccept(
          PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind, deviceTouchSlop) &&
      takes(globalDistanceMoved);
}

/// A row in the hand, and then on its way to its place.
class _Held {
  _Held(
    TickerProvider vsync, {
    required this.rows,
    required this.key,
    required this.from,
    required this.grab,
    required double y,
  })  : to = from,
        origin = from,
        y = ValueNotifier(y),
        lift = M3Spring(vsync: vsync),
        settle = M3Spring(vsync: vsync, tolerance: M3Spring.pixels);

  final Object rows;
  final Object key;

  /// Where it is in the list now, and where it would land.
  int from;
  int to;

  /// Where it was picked up, for the corners it had.
  final int origin;

  /// How far below its top the finger is.
  final double grab;

  /// Its top in the view.
  final ValueNotifier<double> y;
  final M3Spring lift;
  final M3Spring settle;

  Ticker? scroller;
  VoidCallback? resetClock;
  bool settling = false;

  /// The place it is settling into, in the list.
  double slot = 0;

  double height(_M3QueueListState list) => list._rows(rows)?.rowHeight ?? 0;

  void dispose() {
    scroller?.dispose();
    y.dispose();
    lift.dispose();
    settle.dispose();
  }
}

class _Ghost {
  _Ghost(TickerProvider vsync, this.child, this.top, this.height)
      : rise = M3Spring(vsync: vsync),
        fade = M3Spring(vsync: vsync);

  final Widget child;
  final double top;
  final double height;
  final M3Spring rise;
  final M3Spring fade;

  void dispose() {
    rise.dispose();
    fade.dispose();
  }
}

class _RowDrag extends Drag {
  _RowDrag(this.list, this.held, this.at);

  final _M3QueueListState list;
  final _Held held;
  Offset at;

  @override
  void update(DragUpdateDetails details) {
    at += details.delta;
    list._moveTo(held, at);
  }

  @override
  void end(DragEndDetails details) =>
      list._drop(held, details.velocity.pixelsPerSecond.dy);

  @override
  void cancel() {
    if (list.mounted && list._held == held && !held.settling) list._letGo();
  }
}

/// Paints its child moved, scaled and faded, without building or laying out.
class _Moved extends SingleChildRenderObjectWidget {
  const _Moved({
    required this.repaint,
    required this.offset,
    this.scale,
    this.opacity,
    this.hidden = false,
    super.child,
  });

  final Listenable repaint;
  final Offset Function() offset;
  final double Function()? scale;
  final double Function()? opacity;
  final bool hidden;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMoved(repaint, offset, scale, opacity, hidden);

  @override
  void updateRenderObject(BuildContext context, _RenderMoved renderObject) =>
      renderObject.update(repaint, offset, scale, opacity, hidden);
}

class _RenderMoved extends RenderProxyBox {
  _RenderMoved(
      this._repaint, this._offset, this._scale, this._opacity, this._hidden);

  Listenable _repaint;
  Offset Function() _offset;
  double Function()? _scale;
  double Function()? _opacity;
  bool _hidden;

  void update(Listenable repaint, Offset Function() offset,
      double Function()? scale, double Function()? opacity, bool hidden) {
    if (attached) {
      _repaint.removeListener(markNeedsPaint);
      repaint.addListener(markNeedsPaint);
    }
    _repaint = repaint;
    _offset = offset;
    _scale = scale;
    _opacity = opacity;
    _hidden = hidden;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _repaint.removeListener(markNeedsPaint);
    super.detach();
  }

  Matrix4 get _transform {
    final at = _offset();
    final scale = _scale?.call() ?? 1;
    final centre = size.center(Offset.zero);
    return Matrix4.identity()
      ..translateByDouble(at.dx + centre.dx, at.dy + centre.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-centre.dx, -centre.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final opacity = (_opacity?.call() ?? 1).clamp(0.0, 1.0);
    if (_hidden || child == null || opacity == 0) return;
    void moved(PaintingContext context, Offset offset) {
      final at = _offset();
      if ((_scale?.call() ?? 1) == 1) {
        context.paintChild(child!, offset + at);
      } else {
        context.pushTransform(
            needsCompositing, offset, _transform, super.paint);
      }
    }

    if (opacity == 1) {
      moved(context, offset);
    } else {
      context.pushOpacity(offset, (opacity * 255).round(), moved);
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      // The row may be painted outside the box it was given.
      hitTestChildren(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);
}
