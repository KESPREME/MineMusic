import 'package:flutter/material.dart';

import '../../../models/track.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../components/m3_shaped_art.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_type.dart';

/// The song as a card to show someone.
Future<void> openM3SongCode(BuildContext context, Track track) =>
    openM3Dialog<void>(context, builder: (_) => M3SongCodeDialog(track: track));

class M3SongCodeDialog extends StatelessWidget {
  const M3SongCodeDialog({super.key, required this.track});

  final Track track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return M3Dialog(
      title: track.trackName,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: M3ShapedArt(
              image: m3CoverProvider(track.albumArtUrl),
              size: 160,
            ),
          ),
          const SizedBox(height: 16),
          Text(track.artistName,
              textAlign: TextAlign.center,
              style: M3Type.of(context)
                  .baseline
                  .bodyLarge!
                  .copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 24; i++)
                    Container(
                      width: 4,
                      height: 8.0 + (i % 5) * 6,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: ShapeDecoration(
                          color: scheme.primary, shape: const StadiumBorder()),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        M3Button(label: 'Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
