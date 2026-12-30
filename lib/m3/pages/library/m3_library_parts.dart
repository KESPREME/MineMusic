import 'package:flutter/material.dart';

import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../components/m3_press.dart';
import '../../components/m3_toolbar.dart';
import '../../components/m3_track_row.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';

String m3Count(int n, [String one = 'song', String? many]) =>
    n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';

/// A cover that fills its box, with a glyph while there is none.
class M3Art extends StatelessWidget {
  const M3Art(this.url, {super.key, this.icon = Icons.music_note_rounded});

  final String url;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(child: Icon(icon, color: scheme.onSurfaceVariant)),
    );
    final image = m3CoverProvider(url);
    if (image == null) return blank;
    return Image(
      image: ResizeImage.resizeIfNeeded(400, null, image),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => blank,
      frameBuilder: (_, child, frame, sync) =>
          sync || frame != null ? child : blank,
    );
  }
}

/// One choice of several, in a sheet. Returns the one picked.
Future<T?> showM3Choice<T>(
  BuildContext context, {
  required String title,
  required List<T> values,
  required T selected,
  required String Function(T) label,
  required IconData Function(T) icon,
}) =>
    openM3Sheet<T>(
      context,
      label: title,
      builder: (sheet, scroll) => ListView(
        controller: scroll,
        shrinkWrap: true,
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(sheet).bottom),
        children: [
          M3SheetHeading(title),
          M3SheetGroup(
            children: [
              for (final value in values)
                M3SheetRow(
                  key: ValueKey(value),
                  icon: icon(value),
                  label: label(value),
                  active: value == selected,
                  selected: value == selected,
                  onTap: () => Navigator.of(sheet).pop(value),
                ),
            ],
          ),
        ],
      ),
    );

/// A yes or no before something that cannot be undone.
Future<bool> m3Confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await openM3Dialog<bool>(
      context,
      builder: (dialog) => M3Dialog(
        title: title,
        content: Text(message),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.of(dialog).pop(false),
          ),
          M3Button(
            label: action,
            onPressed: () => Navigator.of(dialog).pop(true),
          ),
        ],
      ),
    ) ??
    false;

/// The sort in use, as a button that changes it.
class M3SortButton extends StatelessWidget {
  const M3SortButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: M3Press(
        onTap: onTap,
        semanticLabel: 'Sort by, $label',
        stateLayerShape: (_) => const StadiumBorder(),
        builder: (context, pressed, states) => ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: kMinInteractiveDimension),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.swap_vert_rounded, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: M3Type.of(context)
                        .emphasized
                        .labelLarge!
                        .copyWith(color: scheme.primary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Play and Shuffle for a list of songs.
class M3PlayRow extends StatelessWidget {
  const M3PlayRow({super.key, required this.onPlay, required this.onShuffle});

  /// Null when there is nothing to play.
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Row(
          children: [
            Expanded(
              child: M3Button(
                label: 'Play',
                icon: Icons.play_arrow_rounded,
                size: M3ButtonSize.medium,
                onPressed: onPlay,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: M3Button(
                label: 'Shuffle',
                icon: Icons.shuffle_rounded,
                size: M3ButtonSize.medium,
                variant: M3ButtonVariant.tonal,
                onPressed: onShuffle,
              ),
            ),
          ],
        ),
      );
}

/// The actions on the songs picked out, floating over the page.
class M3SelectionBar extends StatelessWidget {
  const M3SelectionBar(
      {super.key, required this.visible, required this.actions});

  final bool visible;
  final List<M3ToolbarAction> actions;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: M3Toolbar.floating(actions: actions, visible: visible),
      );
}

/// Where a row stands in a list that is not an [M3RowGroup].
M3RowPosition m3Position(int index, int count) =>
    M3RowPosition.of(index, count);

const double kM3CardCorner = M3Corners.large;
