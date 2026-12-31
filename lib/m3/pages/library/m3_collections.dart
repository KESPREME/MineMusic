import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../components/m3_buttons.dart';
import '../../components/m3_press.dart';
import '../../../widgets/picture_flight.dart';
import '../../components/m3_track_row.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../m3_page.dart';
import 'm3_shifter.dart';

/// A playlist, album or artist as a card or a row.
class M3Collection {
  const M3Collection({
    required this.id,
    required this.title,
    this.subtitle,
    required this.art,
    this.cover,
    required this.page,
    this.round = false,
    this.current = false,
    this.playing = false,
    this.onMore,
    this.endAction,
  });

  final String id;
  final String title;
  final String? subtitle;

  /// Fills whatever square it is given.
  final WidgetBuilder art;

  /// Where [art] comes from, if the page takes its colours from it.
  final String? cover;
  final WidgetBuilder page;

  /// An artist.
  final bool round;
  final bool current;
  final bool playing;
  final VoidCallback? onMore;

  /// Swiping the row away, in the list.
  final M3RowAction? endAction;
}

double _cornerOf(M3Collection item, double side) =>
    item.round ? side / 2 : M3Corners.large;

/// Rows or a grid of [items], each card moving to its new place on a switch.
class M3CollectionSliver extends StatelessWidget {
  M3CollectionSliver({
    super.key,
    required List<M3Collection> items,
    required this.grid,
    required this.shifter,
  })  : count = items.length,
        itemAt = ((i) => items[i]);

  /// For long lists: an item is made only when its row or card is built.
  const M3CollectionSliver.builder({
    super.key,
    required this.count,
    required this.itemAt,
    required this.grid,
    required this.shifter,
  });

  final int count;
  final M3Collection Function(int index) itemAt;
  final bool grid;
  final M3Shifter shifter;

  static int columnsFor(double width) => math.max(2, width ~/ 180);

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        sliver: grid ? _grid(context) : _list(),
      );

  Widget _list() => SliverList.separated(
        itemCount: count,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) {
          final item = itemAt(i);
          return M3Shift(
            key: ValueKey(item.id),
            shifter: shifter,
            id: item.id,
            child: _Row(item, M3RowPosition.of(i, count)),
          );
        },
      );

  Widget _grid(BuildContext context) => SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = columnsFor(width);
          final side = (width - (columns - 1) * 12) / columns;
          final scaler = MediaQuery.textScalerOf(context);
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 16,
              mainAxisExtent: side + 8 + scaler.scale(24) + scaler.scale(20) + 4,
            ),
            itemCount: count,
            itemBuilder: (context, i) {
              final item = itemAt(i);
              return M3Shift(
                key: ValueKey(item.id),
                shifter: shifter,
                id: item.id,
                child: M3CollectionCard(item, side: side),
              );
            },
          );
        },
      );
}

class _Row extends StatelessWidget {
  const _Row(this.item, this.position);

  final M3Collection item;
  final M3RowPosition position;

  @override
  Widget build(BuildContext context) => M3Open(
        page: item.page,
        picture: item.art,
        cover: item.cover,
        corner: _cornerOf(item, 48),
        builder: (context, open) => M3TrackRow(
          title: item.title,
          subtitle: item.subtitle,
          // The row cuts its cover to a soft square, a cookie while it plays.
          cover: PictureTile(
            corner: item.round
                ? 24
                : item.current
                    ? 0
                    : 14,
            shape: !item.round && item.current ? m3FromCookie : null,
            child: item.round
                ? ClipOval(child: item.art(context))
                : item.art(context),
          ),
          current: item.current,
          playing: item.playing,
          position: position,
          onTap: open,
          onLongPress: item.onMore,
          endAction: item.endAction,
          trailing: item.onMore == null
              ? null
              : M3IconButton(
                  icon: Icons.more_vert_rounded,
                  semanticLabel: 'More for ${item.title}',
                  onPressed: item.onMore,
                ),
        ),
      );
}

/// A card of [side] wide: the picture, then two lines.
class M3CollectionCard extends StatelessWidget {
  const M3CollectionCard(this.item, {super.key, required this.side});

  final M3Collection item;
  final double side;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final corner = _cornerOf(item, side);
    final align = item.round ? TextAlign.center : TextAlign.start;
    return M3Open(
      page: item.page,
      picture: item.art,
      cover: item.cover,
      corner: corner,
      builder: (context, open) => M3Press(
        onTap: open,
        onLongPress: item.onMore,
        semanticLabel: [
          item.title,
          if (item.subtitle != null) item.subtitle!,
          if (item.current) item.playing ? 'now playing' : 'paused',
        ].join(', '),
        stateLayerShape: (_) => RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(M3Corners.large)),
        builder: (context, pressed, states) => SizedBox(
          width: side,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Transform.scale(
                scale: 1 - .04 * pressed,
                child: PictureTile(
                  corner: corner,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(corner),
                    child: SizedBox.square(
                        dimension: side, child: item.art(context)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: item.round
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (item.current) ...[
                    Icon(
                      item.playing
                          ? Icons.graphic_eq_rounded
                          : Icons.pause_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: align,
                      style: type.emphasized.titleSmall!.copyWith(
                          color: item.current
                              ? scheme.primary
                              : scheme.onSurface),
                    ),
                  ),
                ],
              ),
              if (item.subtitle != null)
                Text(
                  item.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: align,
                  style: type.baseline.bodySmall!
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row of cards that scrolls sideways.
class M3CollectionShelf extends StatelessWidget {
  const M3CollectionShelf(
      {super.key, required this.items, this.leading, this.side = 132});

  final List<M3Collection> items;

  /// A first tile of its own, such as "New playlist".
  final Widget? leading;
  final double side;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final first = leading == null ? 0 : 1;
    return SizedBox(
      height: side + 8 + scaler.scale(24) + scaler.scale(20) + 4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        itemCount: items.length + first,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) => i < first
            ? Align(alignment: Alignment.topCenter, child: leading)
            : M3CollectionCard(items[i - first],
                key: ValueKey(items[i - first].id), side: side),
      ),
    );
  }
}
