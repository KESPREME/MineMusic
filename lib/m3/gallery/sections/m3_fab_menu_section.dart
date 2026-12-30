import 'package:flutter/material.dart';

import '../../components/m3_fab_menu.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// The FAB menu, opened and closed by the tape or by hand.
class M3FabMenuSection extends StatefulWidget {
  const M3FabMenuSection({super.key});

  @override
  State<M3FabMenuSection> createState() => _M3FabMenuSectionState();
}

class _M3FabMenuSectionState extends State<M3FabMenuSection> {
  ValueNotifier<int>? _beat;
  bool _open = false;

  void _onBeat() => setState(() => _open = _beat!.value.isOdd);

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

  List<M3FabMenuItem> get _items => [
        M3FabMenuItem(
            icon: Icons.playlist_add_rounded,
            label: 'New playlist',
            onTap: () {}),
        M3FabMenuItem(
            icon: Icons.link_rounded, label: 'Import a link', onTap: () {}),
        M3FabMenuItem(
            icon: Icons.folder_open_rounded,
            label: 'Add songs from this phone',
            onTap: () {}),
      ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text('FAB menu',
              style: M3Type.of(context).emphasized.titleSmall),
        ),
        // Room above the button for what it opens.
        SizedBox(
          height: 260,
          child: Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: M3FabMenu(
              items: _items,
              open: _open,
              onOpenChanged: (open) => setState(() => _open = open),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Directionality(
          textDirection: TextDirection.rtl,
          child: SizedBox(
            height: 260,
            child: Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: M3FabMenu(items: _items),
            ),
          ),
        ),
      ],
    );
  }
}
