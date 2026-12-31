import 'package:flutter/material.dart';

import '../../components/m3_snack.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Snack bars with and without undo.
class M3SnackSection extends StatefulWidget {
  const M3SnackSection({super.key});

  @override
  State<M3SnackSection> createState() => _M3SnackSectionState();
}

class _M3SnackSectionState extends State<M3SnackSection> {
  ValueNotifier<int>? _beat;

  void _onBeat() {
    if (_beat!.value.isOdd) {
      showM3Snack(context, message: 'Removed from queue', onUndo: () {});
    } else {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text('Snack bars',
              style: M3Type.of(context).emphasized.titleSmall),
        ),
        FilledButton(
          onPressed: () => showM3Snack(context,
              message: 'Removed from queue', onUndo: () {}),
          child: const Text('With undo'),
        ),
        FilledButton.tonal(
          onPressed: () => showM3Snack(context,
              message:
                  'A very long song name was added to a playlist with an even '
                  'longer name, which nobody will read to the end'),
          child: const Text('Long, no action'),
        ),
      ],
    );
  }
}
