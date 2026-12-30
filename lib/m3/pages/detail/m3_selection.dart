import 'package:flutter/material.dart';

import '../../components/m3_buttons.dart';
import '../../components/m3_toolbar.dart';
import '../../tokens/m3_type.dart';
import 'm3_detail_frame.dart';

/// The bar while songs are picked out: how many, all of them, and out.
class M3SelectionBar extends StatelessWidget {
  const M3SelectionBar({
    super.key,
    required this.count,
    required this.all,
    required this.onClose,
    required this.onAll,
  });

  final int count;
  final bool all;
  final VoidCallback onClose;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            8, MediaQuery.paddingOf(context).top, 8, 0),
        child: SizedBox(
          height: kM3DetailBar,
          child: Row(
            children: [
              M3IconButton(
                icon: Icons.close_rounded,
                semanticLabel: 'Stop selecting',
                onPressed: onClose,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '$count selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: M3Type.of(context)
                        .emphasized
                        .titleLarge!
                        .copyWith(color: scheme.onSurface),
                  ),
                ),
              ),
              M3IconButton(
                icon: all ? Icons.deselect_rounded : Icons.select_all_rounded,
                semanticLabel: all ? 'Select none' : 'Select all',
                onPressed: onAll,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What can be done with the picked songs.
Widget m3SelectionToolbar({
  required VoidCallback onPlay,
  required VoidCallback onQueue,
  required VoidCallback onDownload,
  required VoidCallback onAddTo,
  VoidCallback? onRemove,
}) =>
    M3Toolbar.floating(actions: [
      M3ToolbarAction(
          icon: Icons.play_arrow_rounded, label: 'Play', onTap: onPlay),
      M3ToolbarAction(
          icon: Icons.queue_music_rounded,
          label: 'Add to queue',
          onTap: onQueue),
      M3ToolbarAction(
          icon: Icons.download_rounded,
          label: 'Download',
          onTap: onDownload),
      M3ToolbarAction(
          icon: Icons.playlist_add_rounded,
          label: 'Add to a playlist',
          onTap: onAddTo),
      if (onRemove != null)
        M3ToolbarAction(
          icon: Icons.delete_outline_rounded,
          label: 'Remove',
          onTap: onRemove),
    ]);
