import 'package:flutter/material.dart';

import '../../components/m3_dialog.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Opens the dialogs. The tape opens and closes the first.
class M3DialogSection extends StatefulWidget {
  const M3DialogSection({super.key});

  @override
  State<M3DialogSection> createState() => _M3DialogSectionState();
}

class _M3DialogSectionState extends State<M3DialogSection> {
  ValueNotifier<int>? _beat;
  bool _open = false;

  void _onBeat() {
    if (_beat!.value.isOdd) {
      if (!_open) _show();
    } else if (_open) {
      Navigator.of(context, rootNavigator: true).pop();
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

  Future<void> _show(
      {bool icon = true, int lines = 1, bool rtl = false}) async {
    _open = true;
    await showM3Dialog<void>(
      context: context,
      builder: (context) {
        final dialog = M3Dialog(
          icon: icon ? Icons.delete_outline_rounded : null,
          title: 'Remove download?',
          content: Text('The song stays in your library. ' * lines),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Keep')),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Remove')),
          ],
        );
        return rtl
            ? Directionality(textDirection: TextDirection.rtl, child: dialog)
            : dialog;
      },
    );
    _open = false;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text('Dialogs',
              style: M3Type.of(context).emphasized.titleSmall),
        ),
        FilledButton(onPressed: _show, child: const Text('With icon')),
        FilledButton.tonal(
            onPressed: () => _show(icon: false, lines: 40),
            child: const Text('Long text')),
        TextButton(
            onPressed: () => _show(rtl: true),
            child: const Text('Right to left')),
      ],
    );
  }
}
