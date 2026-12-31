// lib/widgets/transition_visual_clock.dart
//
// The mix's pictures on the display clock.
//
// The engine samples a mix every 30 ms, and has to: that tick sets the audio
// gains. Drawn straight from those samples, a 120 Hz screen shows the dissolve
// move once in three or four frames and sit still in between. The audio is not
// touched here. This clock only carries the PICTURE on between two samples, at
// the rate the engine reports (the overlap's length over the play speed):
//
//   * it runs at most [maxLeadMs] past the last sample (a pause publishes
//     nothing, so it must not run on for ever),
//   * it never goes backwards (a sample that lands behind it waits to be caught
//     up with), and never past 1,
//   * a sample ahead of it is taken at once,
//   * its ticker runs only while a mix is fading and there is lead left to use,
//     so it costs nothing at rest and sleeps with the screen (TickerMode).
//
// BitChord's AutoMix reveal follows the same rule: extrapolate from the last
// audio sample by at most 0.12 s, never backwards.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/transition/transition_engine.dart';

class TransitionVisualClock extends ChangeNotifier
    implements ValueListenable<double> {
  /// Starts reading [source] at once; [vsync] gives it its ticker. A test passes
  /// [wallMs] to replace the stopwatch that stamps a sample between two frames.
  TransitionVisualClock({
    required ValueListenable<TransitionUiState> source,
    required TickerProvider vsync,
    double Function()? wallMs,
  })  : _source = source,
        _wallOverride = wallMs {
    _wallAtFrameMs = _wall();
    _ticker = vsync.createTicker(_onTick);
    _source.addListener(_onSource);
    _onSource();
  }

  /// How far past the last engine sample the picture may run, ms.
  static const double maxLeadMs = 120;

  final ValueListenable<TransitionUiState> _source;
  final double Function()? _wallOverride;
  final Stopwatch _stopwatch = Stopwatch()..start();
  late final Ticker _ticker;

  // The engine's last word.
  bool _fading = false;
  String? _outgoing;
  String? _incoming;
  double _sample = 0;
  double _sampleAtMs = 0;
  double _perMs = 0;

  // What the pictures read.
  double _shown = 0;

  // ONE timeline for frames and for samples. While the ticker runs it is
  // advanced by the frame clock's own elapsed time; a sample that arrives
  // between frames is placed at "the last frame plus the wall time since". The
  // same pairing as LyricClock: frame time is what a widget test advances, and
  // on a device the two agree to within a frame.
  double _frameMs = 0;
  double _wallAtFrameMs = 0;
  Duration _lastElapsed = Duration.zero;
  bool _firstTick = true;

  double _wall() =>
      _wallOverride?.call() ?? _stopwatch.elapsedMicroseconds / 1000.0;

  double _nowMs() => _frameMs + (_wall() - _wallAtFrameMs);

  /// Progress as the pictures should draw it right now.
  @override
  double get value => _shown;

  /// Whether the ticker is running (it is not while idle or out of lead).
  @visibleForTesting
  bool get isRunning => _ticker.isActive;

  void _onSource() {
    final s = _source.value;
    if (s.phase != TransitionPhase.fading) {
      _fading = false;
      if (_ticker.isActive) _ticker.stop();
      return;
    }
    final continuing = _fading &&
        s.outgoingId == _outgoing &&
        s.incomingId == _incoming;
    _fading = true;
    _outgoing = s.outgoingId;
    _incoming = s.incomingId;
    _sample = s.progress;
    _sampleAtMs = _nowMs();
    _perMs = s.spanMs > 0 ? 1 / s.spanMs : 0.0;

    final next = continuing ? math.max(_shown, _sample) : _sample;
    if (next != _shown) {
      _shown = next;
      notifyListeners();
    }
    if (_perMs > 0 && _shown < 1.0) {
      _start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _start() {
    if (_ticker.isActive) return;
    // Carry the timeline across the gap the ticker was stopped for.
    _frameMs = _nowMs();
    _wallAtFrameMs = _wall();
    _lastElapsed = Duration.zero;
    _firstTick = true;
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    // A ticker's first reading is zero however long it waited for its frame, so
    // that frame is placed by the wall instead.
    _frameMs = _firstTick
        ? _nowMs()
        : _frameMs + (elapsed - _lastElapsed).inMicroseconds / 1000.0;
    _firstTick = false;
    _lastElapsed = elapsed;
    _wallAtFrameMs = _wall();

    final lead = (_frameMs - _sampleAtMs).clamp(0.0, maxLeadMs);
    final want = math.min(1.0, _sample + _perMs * lead);
    if (want > _shown) {
      _shown = want;
      notifyListeners();
    }
    if (lead >= maxLeadMs || _shown >= 1.0) _ticker.stop();
  }

  @override
  void dispose() {
    _source.removeListener(_onSource);
    _ticker.dispose();
    super.dispose();
  }
}

/// [ValueListenableBuilder] for the engine's state that also hands the builder
/// a [TransitionVisualClock]'s progress.
///
/// [builder] runs as it always did, on every engine sample. Put what moves
/// frame by frame under a `ValueListenableBuilder<double>` on `progress` and
/// pass the rest as its `child`, so a frame rebuilds that one widget and not the
/// subtree. Read `progress`, not `state.progress`: the latter is the engine's
/// sample, up to 30 ms old.
class MixProgressBuilder extends StatefulWidget {
  const MixProgressBuilder({
    super.key,
    required this.state,
    required this.builder,
  });

  final ValueListenable<TransitionUiState> state;
  final Widget Function(BuildContext context, TransitionUiState state,
      ValueListenable<double> progress) builder;

  @override
  State<MixProgressBuilder> createState() => _MixProgressBuilderState();
}

class _MixProgressBuilderState extends State<MixProgressBuilder>
    with TickerProviderStateMixin {
  // Not a SingleTickerProviderStateMixin: a swapped `state` makes a second clock,
  // and so a second ticker, from this State.
  late TransitionVisualClock _clock;

  @override
  void initState() {
    super.initState();
    _clock = TransitionVisualClock(source: widget.state, vsync: this);
  }

  @override
  void didUpdateWidget(MixProgressBuilder old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _clock.dispose();
      _clock = TransitionVisualClock(source: widget.state, vsync: this);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TransitionUiState>(
      valueListenable: widget.state,
      builder: (context, s, _) => widget.builder(context, s, _clock),
    );
  }
}
