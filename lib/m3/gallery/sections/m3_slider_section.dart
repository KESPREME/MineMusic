import 'package:flutter/material.dart';

import '../../components/m3_slider.dart';
import '../../motion/m3_spring_builder.dart';
import '../gallery_tape.dart';
import 'specimen.dart';

/// Every state of [M3Slider]. On each beat of the tape the handles are taken
/// and moved, or let go and moved back.
class M3SliderSection extends StatefulWidget {
  const M3SliderSection({super.key});

  @override
  State<M3SliderSection> createState() => _M3SliderSectionState();
}

class _M3SliderSectionState extends State<M3SliderSection> {
  static const List<String> _bands = ['60', '230', '910', '3.6k', '14k'];
  static const double _range = 12;

  double _level = 0.3;
  double _balance = -4;
  final List<double> _gains = [6, 3, 0, -3, 5];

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
        _level = _held ? 0.8 : 0.3;
        _balance = _held ? 6 : -4;
        for (var i = 0; i < _gains.length; i++) {
          _gains[i] = -_gains[i];
        }
      });

  @override
  void dispose() {
    _tape?.removeListener(_onBeat);
    super.dispose();
  }

  static String _db(double v) =>
      '${v > 0 ? '+' : ''}${v.toStringAsFixed(0)} dB';

  /// Carries [value] on a spring, as the tape moves it with no finger.
  Widget _glide(double value, Widget Function(double value) build) =>
      M3SpringBuilder(target: value, builder: (_, at, __) => build(at));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Specimen(
            'Standard',
            _glide(
              _level,
              (at) => M3Slider(
                value: at,
                held: _held,
                semanticLabel: 'Level',
                onChanged: (v) => setState(() => _level = v),
              ),
            ),
          ),
          Specimen(
            'Centred, catching at zero',
            _glide(
              _balance,
              (at) => M3Slider(
                value: at,
                min: -_range,
                max: _range,
                centred: true,
                held: _held,
                format: _db,
                step: 1,
                semanticLabel: 'Balance',
                onChanged: (v) => setState(() => _balance = v),
              ),
            ),
          ),
          Specimen(
            'Equalizer bands',
            SizedBox(
              height: 228,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (final (i, band) in _bands.indexed)
                    Column(
                      children: [
                        const SizedBox(height: 16),
                        Expanded(
                          child: _glide(
                            _gains[i],
                            (at) => M3Slider(
                              value: at,
                              min: -_range,
                              max: _range,
                              centred: true,
                              axis: Axis.vertical,
                              held: _held && i == 1,
                              format: _db,
                              step: 1,
                              semanticLabel: '$band hertz',
                              onChanged: (v) => setState(() => _gains[i] = v),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(band, style: text.labelMedium),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const Specimen('Disabled', M3Slider(value: 0.6, onChanged: null)),
          Specimen(
            'Right to left',
            Directionality(
              textDirection: TextDirection.rtl,
              child: M3Slider(
                value: _level,
                semanticLabel: 'Level, right to left',
                onChanged: (v) => setState(() => _level = v),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
