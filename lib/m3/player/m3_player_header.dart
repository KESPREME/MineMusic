import 'package:flutter/material.dart';

import '../../models/track.dart';
import '../components/m3_buttons.dart';
import '../components/m3_press.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';
import 'm3_flight.dart';
import 'm3_player_swap.dart';

/// The song view's top row: put the player away, where the songs come from,
/// more about this one.
class M3PlayerTopBar extends StatelessWidget {
  const M3PlayerTopBar({
    super.key,
    required this.source,
    required this.onMinimize,
    required this.onMore,
  });

  final String source;
  final VoidCallback? onMinimize;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          M3IconButton(
            icon: Icons.keyboard_arrow_down_rounded,
            semanticLabel: 'Minimize player',
            onPressed: onMinimize,
          ),
          Expanded(
            child: MergeSemantics(
              // Two lines must never outgrow the row.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Playing from',
                      maxLines: 1,
                      style: type.baseline.labelSmall!
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                    Text(
                      source,
                      maxLines: 1,
                      style: type.emphasized.labelMedium!
                          .copyWith(color: scheme.onSurface),
                    ),
                  ],
                ),
              ),
            ),
          ),
          M3IconButton(
            icon: Icons.more_vert_rounded,
            semanticLabel: 'More options',
            onPressed: onMore,
          ),
        ],
      ),
    );
  }
}

/// Title over artist. The box holds two rows to tap; what flies to the mini
/// player is just the two lines in it.
class M3PlayerNames extends StatelessWidget {
  const M3PlayerNames({
    super.key,
    required this.track,
    required this.titleHeight,
    required this.artistHeight,
    required this.titleLine,
    required this.artistLine,
    required this.onTitle,
    required this.onArtist,
    this.onBack,
  });

  final Track track;
  final double titleHeight;
  final double artistHeight;
  final double titleLine;
  final double artistLine;

  /// Null where there is no such page.
  final VoidCallback? onTitle;
  final VoidCallback? onArtist;

  /// In the header both rows go back to the song.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    const soft = TextOverflow.ellipsis;

    Widget target(String text, String hint, VoidCallback? onTap) => onTap == null
        ? Semantics(container: true, label: text, child: const SizedBox.expand())
        : M3Press(
            onTap: onTap,
            semanticLabel: '$text, $hint',
            stateLayerColor: scheme.onSurface,
            stateLayerShape: (_) => RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(M3Corners.medium)),
            builder: (context, _, __) => const SizedBox.expand(),
          );

    return Stack(
      children: [
        PositionedDirectional(
          start: 0,
          end: 0,
          top: titleHeight - titleLine,
          height: titleLine + artistLine,
          child: M3FlightAnchor(
            end: M3FlightEnd.player,
            part: M3FlightPart.names,
            child: ExcludeSemantics(
              child: M3Swap(
                identity: track.id,
                from: const Offset(0, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: titleLine,
                      child: Text(
                        track.trackName,
                        maxLines: 1,
                        softWrap: false,
                        overflow: soft,
                        style: type.emphasized.headlineSmall!
                            .copyWith(color: scheme.onSurface),
                      ),
                    ),
                    SizedBox(
                      height: artistLine,
                      child: Text(
                        track.artistName,
                        maxLines: 1,
                        softWrap: false,
                        overflow: soft,
                        style: type.baseline.titleMedium!
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: titleHeight,
          child: target(
            track.trackName,
            onBack != null ? 'back to song' : 'open album',
            onBack ?? onTitle,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: artistHeight,
          child: target(
            track.artistName,
            onBack != null ? 'back to song' : 'open artist',
            onBack ?? onArtist,
          ),
        ),
      ],
    );
  }
}
