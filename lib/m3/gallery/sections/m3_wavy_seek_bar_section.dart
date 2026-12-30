import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/m3_wavy_seek_bar.dart';
import '../gallery_tape.dart';
import 'specimen.dart';

/// Every state of [M3WavySeekBar]. On each beat of the tape the live bar
/// pauses or resumes, one is touched or let go, and one hands over.
class M3WavySeekBarSection extends StatefulWidget {
  const M3WavySeekBarSection({super.key});

  @override
  State<M3WavySeekBarSection> createState() => _M3WavySeekBarSectionState();
}

class _M3WavySeekBarSectionState extends State<M3WavySeekBarSection> {
  static const Duration _song = Duration(minutes: 2, seconds: 37);
  static const Duration _tick = Duration(milliseconds: 500);

  /// Where a song is left, and where the next one is taken up.
  static const Duration _leaving = Duration(minutes: 2, seconds: 20);
  static const Duration _arriving = Duration(seconds: 6);

  final _live = ValueNotifier(const Duration(minutes: 1, seconds: 6));
  final _next = ValueNotifier(_leaving);
  final _still = ValueNotifier(const Duration(minutes: 1, seconds: 6));
  final _start = ValueNotifier(const Duration(seconds: 3));
  final _buffered = ValueNotifier(const Duration(minutes: 2));
  final _long = ValueNotifier(const Duration(hours: 1, minutes: 2));

  ValueNotifier<int>? _tape;
  Timer? _clock;
  int _beat = 0;

  @override
  void initState() {
    super.initState();
    // The player's part: a report now and then.
    _clock = Timer.periodic(_tick, (_) {
      if (_beat.isOdd) return;
      final to = _live.value + _tick;
      _live.value = to >= _song ? Duration.zero : to;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tape = GalleryTape.of(context);
    if (tape == _tape) return;
    _tape?.removeListener(_onBeat);
    _tape = tape..addListener(_onBeat);
  }

  void _onBeat() {
    setState(() => _beat = _tape!.value);
    _next.value = _beat.isOdd ? _arriving : _leaving;
  }

  @override
  void dispose() {
    _tape?.removeListener(_onBeat);
    _clock?.cancel();
    for (final notifier in [_live, _next, _still, _start, _buffered, _long]) {
      notifier.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    M3WavySeekBar bar(
      ValueNotifier<Duration> position, {
      bool playing = true,
      Duration duration = _song,
      bool held = false,
      Object? handover,
    }) =>
        M3WavySeekBar(
          position: position,
          duration: duration,
          playing: playing,
          held: held,
          handover: handover,
          onSeekEnd: (to) => position.value = to,
        );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Wavy seek bar', style: Theme.of(context).textTheme.titleLarge),
          Specimen('Playing and pausing', bar(_live, playing: _beat.isEven)),
          Specimen('Touched', bar(_still, held: _beat.isOdd)),
          Specimen('Handing over to the next song',
              bar(_next, handover: _beat.isOdd ? _beat : null)),
          Specimen(
            'Buffered, with an AutoMix mark',
            M3WavySeekBar(
              position: _still,
              duration: _song,
              buffered: _buffered,
              playing: false,
              markAt: const Duration(minutes: 2, seconds: 16),
              onSeekEnd: (to) => _still.value = to,
            ),
          ),
          Specimen('Near the start, so flat', bar(_start)),
          Specimen('Over an hour long',
              bar(_long, duration: const Duration(hours: 2, minutes: 4))),
          Specimen('No length yet', bar(_start, duration: Duration.zero)),
          Specimen(
            'Right to left',
            Directionality(textDirection: TextDirection.rtl, child: bar(_live)),
          ),
        ],
      ),
    );
  }
}
