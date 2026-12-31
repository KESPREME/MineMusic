import 'package:flutter/material.dart';

import '../../components/m3_sheet.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Opens the sheets. The tape opens and closes the short one.
class M3SheetSection extends StatefulWidget {
  const M3SheetSection({super.key});

  @override
  State<M3SheetSection> createState() => _M3SheetSectionState();
}

class _M3SheetSectionState extends State<M3SheetSection> {
  ValueNotifier<int>? _beat;
  bool _open = false;

  void _onBeat() {
    if (_beat!.value.isOdd) {
      if (!_open) _short();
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

  Future<void> _short({bool dismissible = true, bool rtl = false}) async {
    _open = true;
    await showM3Sheet<void>(
      context: context,
      isDismissible: dismissible,
      builder: (context, scroll) => Directionality(
        textDirection: rtl ? TextDirection.rtl : Directionality.of(context),
        child: SingleChildScrollView(
          controller: scroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (icon, label) in const [
                (Icons.playlist_add_rounded, 'Add to playlist'),
                (Icons.queue_music_rounded, 'Play next'),
                (Icons.share_outlined,
                    'Share this song with somebody who might like it'),
              ])
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.of(context).pop(),
                ),
            ],
          ),
        ),
      ),
    );
    _open = false;
  }

  void _tall() => showM3Sheet<void>(
        context: context,
        expandable: true,
        builder: (context, scroll) => ListView.builder(
          controller: scroll,
          itemCount: 40,
          itemBuilder: (context, i) => ListTile(title: Text('Song ${i + 1}')),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text('Sheets',
              style: M3Type.of(context).emphasized.titleSmall),
        ),
        FilledButton(onPressed: _short, child: const Text('Content sized')),
        FilledButton.tonal(
            onPressed: _tall, child: const Text('Half, then full')),
        OutlinedButton(
            onPressed: () => _short(dismissible: false),
            child: const Text('Not dismissible')),
        TextButton(
            onPressed: () => _short(rtl: true),
            child: const Text('Right to left')),
      ],
    );
  }
}
