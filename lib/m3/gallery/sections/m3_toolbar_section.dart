import 'package:flutter/material.dart';

import '../../components/m3_toolbar.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Floating and docked toolbars, toggling and sliding with the tape.
class M3ToolbarSection extends StatefulWidget {
  const M3ToolbarSection({super.key});

  @override
  State<M3ToolbarSection> createState() => _M3ToolbarSectionState();
}

class _M3ToolbarSectionState extends State<M3ToolbarSection> {
  ValueNotifier<int>? _beat;
  bool _liked = false;
  bool _shown = true;

  void _onBeat() => setState(() {
        _liked = _beat!.value.isOdd;
        _shown = _beat!.value % 4 != 3;
      });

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

  List<M3ToolbarAction> _actions({int extra = 0}) => [
        M3ToolbarAction(
          icon: Icons.favorite_border_rounded,
          selectedIcon: Icons.favorite_rounded,
          label: 'Like',
          selected: _liked,
          onTap: () => setState(() => _liked = !_liked),
        ),
        M3ToolbarAction(
            icon: Icons.shuffle_rounded, label: 'Shuffle', onTap: () {}),
        M3ToolbarAction(
            icon: Icons.share_outlined, label: 'Share', onTap: () {}),
        const M3ToolbarAction(
            icon: Icons.download_outlined, label: 'Download', onTap: null),
        for (var i = 0; i < extra; i++)
          M3ToolbarAction(
              icon: Icons.more_horiz_rounded,
              label: 'More ${i + 1}',
              onTap: () {}),
      ];

  @override
  Widget build(BuildContext context) {
    final type = M3Type.of(context);
    Widget caption(String text) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(text, style: type.emphasized.titleSmall),
        );
    final colors = Theme.of(context).colorScheme;
    final fab = FloatingActionButton(
      backgroundColor: colors.tertiaryContainer,
      foregroundColor: colors.onTertiaryContainer,
      heroTag: null,
      tooltip: 'Play',
      onPressed: () {},
      child: const Icon(Icons.play_arrow_rounded),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        caption('Floating'),
        M3Toolbar.floating(actions: _actions(), visible: _shown),
        caption('Vibrant, with a button'),
        M3Toolbar.floating(actions: _actions(), vibrant: true, fab: fab),
        caption('Too many, right to left'),
        Directionality(
          textDirection: TextDirection.rtl,
          child: M3Toolbar.floating(actions: _actions(extra: 5)),
        ),
        caption('Docked'),
        M3Toolbar.docked(actions: _actions()),
      ],
    );
  }
}
