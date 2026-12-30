import 'package:flutter/material.dart';

import '../../components/m3_switch.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Switches: live, disabled either way, and RTL.
class SwitchSection extends StatefulWidget {
  const SwitchSection({super.key});

  @override
  State<SwitchSection> createState() => _SwitchSectionState();
}

class _SwitchSectionState extends State<SwitchSection> {
  bool _value = false;
  ValueNotifier<int>? _beat;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  void _onBeat() => setState(() => _value = !_value);

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  Widget _line(String label, bool value, ValueChanged<bool>? onChanged) => Row(
        children: [
          Expanded(child: ExcludeSemantics(child: Text(label))),
          M3Switch(value: value, onChanged: onChanged, semanticLabel: label),
        ],
      );

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('Switches',
                style: M3Type.of(context).emphasized.titleMedium),
          ),
          _line('Tap or drag me', _value, (v) => setState(() => _value = v)),
          _line('Disabled, off', false, null),
          _line('Disabled, on', true, null),
          Directionality(
            textDirection: TextDirection.rtl,
            child:
                _line('من اليمين', !_value, (v) => setState(() => _value = !v)),
          ),
        ],
      );
}
