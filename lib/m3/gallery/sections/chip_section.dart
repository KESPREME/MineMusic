import 'package:flutter/material.dart';

import '../../components/m3_chip.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Filter chips: off, on, with an icon, disabled, long and RTL.
class ChipSection extends StatefulWidget {
  const ChipSection({super.key});

  @override
  State<ChipSection> createState() => _ChipSectionState();
}

class _ChipSectionState extends State<ChipSection> {
  static const _moods = ['Chill', 'Energy', 'Focus', 'Party', 'Sleep'];

  final Set<String> _on = {'Energy'};
  ValueNotifier<int>? _beat;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  void _onBeat() => _toggle(_moods[_beat!.value % _moods.length]);

  void _toggle(String mood) => setState(() {
        if (!_on.remove(mood)) _on.add(mood);
      });

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  Widget _chip(String mood, {IconData? icon}) => M3Chip(
        label: mood,
        icon: icon,
        selected: _on.contains(mood),
        onSelected: (_) => _toggle(mood),
      );

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child:
                Text('Chips', style: M3Type.of(context).emphasized.titleMedium),
          ),
          Wrap(spacing: 8, children: [
            for (final mood in _moods) _chip(mood),
            _chip('Downloaded', icon: Icons.download_rounded),
            const M3Chip(label: 'Disabled', selected: false, onSelected: null),
            const M3Chip(label: 'Stuck on', selected: true, onSelected: null),
            _chip('A mood with a name far too long to sit on one line of it'),
          ]),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Wrap(spacing: 8, children: [
              _chip('هادئ'),
              _chip('Energy', icon: Icons.bolt_rounded),
            ]),
          ),
        ],
      );
}
