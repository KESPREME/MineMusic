import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../components/m3_buttons.dart';
import '../components/m3_chip.dart';
import '../components/m3_slider.dart';
import '../tokens/m3_type.dart';
import 'm3_sheet_parts.dart';

/// The time, replaceable in a test.
@visibleForTesting
DateTime Function() m3SleepClock = DateTime.now;

/// The provider does not say when its timer ends, so what was started here is
/// noted. A timer from elsewhere shows without a countdown.
final Expando<({int minutes, DateTime end})> _started = Expando();

Future<void> openM3SleepTimer(BuildContext context) => openM3Sheet<void>(
      context,
      label: 'Sleep timer',
      builder: (_, controller) => _SleepTimer(controller),
    );

class _SleepTimer extends StatefulWidget {
  const _SleepTimer(this.controller);

  final ScrollController controller;

  @override
  State<_SleepTimer> createState() => _SleepTimerState();
}

class _SleepTimerState extends State<_SleepTimer> {
  static const _presets = [15, 30, 45, 60];

  /// The custom length, in minutes.
  double _custom = 20;
  Timer? _second;

  @override
  void dispose() {
    _second?.cancel();
    super.dispose();
  }

  void _count(bool wanted) {
    if (!wanted) {
      _second?.cancel();
      _second = null;
    } else {
      _second ??= Timer.periodic(
          const Duration(seconds: 1), (_) => setState(() {}));
    }
  }

  /// 0 is the end of the song, -1 is off.
  void _set(int minutes) {
    final music = context.read<MusicProvider>();
    final tell = m3Teller(context);
    music.setSleepTimer(minutes);
    _started[music] = minutes > 0
        ? (
            minutes: minutes,
            end: m3SleepClock().add(Duration(minutes: minutes)),
          )
        : null;
    Navigator.of(context).pop();
    tell(switch (minutes) {
      < 0 => 'Sleep timer turned off',
      0 => 'Playback will stop after this song',
      _ => 'Sleep timer set for $minutes minutes',
    });
  }

  void _more() {
    final music = context.read<MusicProvider>();
    final before = _started[music];
    music.extendSleepTimer(10);
    final minutes = music.sleepTimerChoice;
    if (before == null || minutes == null) return;
    setState(() => _started[music] = (
          minutes: minutes,
          end: before.end.add(const Duration(minutes: 10)),
        ));
  }

  static String _clock(Duration left) {
    final seconds = (left.inMilliseconds / 1000).ceil();
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return minutes < 60
        ? '$minutes:$rest'
        : '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}:$rest';
  }

  @override
  Widget build(BuildContext context) {
    final choice =
        context.select<MusicProvider, int?>((p) => p.sleepTimerChoice);
    final started = _started[context.read<MusicProvider>()];
    Duration? left;
    if (choice != null && started != null && started.minutes == choice) {
      final rest = started.end.difference(m3SleepClock());
      if (rest > Duration.zero) left = rest;
    }
    _count(left != null);

    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final minutes = _custom.round();
    final status = switch (choice) {
      null => 'Off',
      0 => 'Stops when this song ends',
      _ when left != null => 'Stops in ${_clock(left)}',
      _ => '$choice minute timer is on',
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        M3SheetHeading(
          'Sleep timer',
          subtitle: status,
          trailing: choice == null
              ? null
              : M3Button(
                  label: 'Turn off',
                  variant: M3ButtonVariant.tonal,
                  onPressed: () => _set(-1),
                ),
        ),
        Flexible(
          child: M3SheetScroll(
            controller: widget.controller,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final preset in _presets)
                      M3Chip(
                        label: '$preset min',
                        selected: choice == preset,
                        onSelected: (_) => _set(preset),
                      ),
                    M3Chip(
                      label: 'End of song',
                      selected: choice == 0,
                      onSelected: (_) => _set(0),
                    ),
                    if (left != null)
                      M3Chip(
                        label: '10 min more',
                        icon: Icons.add_rounded,
                        selected: false,
                        onSelected: (_) => _more(),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'Custom: $minutes ${minutes == 1 ? 'minute' : 'minutes'}',
                  style: type.baseline.titleSmall!
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: M3Slider(
                  value: _custom,
                  min: 1,
                  max: 120,
                  step: 1,
                  semanticLabel: 'Custom minutes',
                  format: (v) => '${v.round()} min',
                  onChanged: (v) => setState(() => _custom = v),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: M3Button(
                  label: 'Start timer',
                  icon: Icons.bedtime_rounded,
                  onPressed: () => _set(_custom.round()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
