import 'package:flutter/material.dart';

import '../../components/m3_volume_slider.dart';
import '../../motion/m3_spring_builder.dart';
import '../gallery_tape.dart';
import 'specimen.dart';

/// Every state of [M3VolumeSlider]. On each beat of the tape it is turned up
/// under a finger, or muted.
class M3VolumeSliderSection extends StatefulWidget {
  const M3VolumeSliderSection({super.key});

  @override
  State<M3VolumeSliderSection> createState() => _M3VolumeSliderSectionState();
}

class _M3VolumeSliderSectionState extends State<M3VolumeSliderSection> {
  double _volume = 0.35;
  ValueNotifier<int>? _tape;
  bool _held = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tape = GalleryTape.of(context);
    if (tape == _tape) return;
    _tape?.removeListener(_onBeat);
    _tape = tape..addListener(_onBeat);
  }

  void _onBeat() => setState(() {
        _held = _tape!.value.isOdd;
        _volume = _held ? 0.9 : 0;
      });

  @override
  void dispose() {
    _tape?.removeListener(_onBeat);
    super.dispose();
  }

  void _set(double volume) => setState(() => _volume = volume);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Volume', style: Theme.of(context).textTheme.titleLarge),
            Specimen(
              'Live',
              M3SpringBuilder(
                target: _volume,
                builder: (_, at, __) => M3VolumeSlider(
                  value: at.clamp(0, 1),
                  held: _held,
                  onChanged: _set,
                ),
              ),
            ),
            Specimen('Muted', M3VolumeSlider(value: 0, onChanged: _set)),
            const Specimen(
                'Disabled', M3VolumeSlider(value: 0.7, onChanged: null)),
            Specimen(
              'Right to left',
              Directionality(
                textDirection: TextDirection.rtl,
                child: M3VolumeSlider(value: _volume, onChanged: _set),
              ),
            ),
          ],
        ),
      );
}
