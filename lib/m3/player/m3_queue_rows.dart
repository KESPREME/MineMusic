import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/track.dart';
import '../../utils/app_image_cache.dart';
import '../../utils/image_quality_utils.dart';
import '../components/m3_buttons.dart';
import '../components/m3_initial_art.dart';
import '../components/m3_press.dart';
import '../components/m3_switch.dart';
import '../components/m3_track_row.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';

/// The fixed heights of the queue at the current text size.
class M3QueueSizes {
  M3QueueSizes.of(BuildContext context)
      : _scaler = MediaQuery.textScalerOf(context),
        _type = M3Type.of(context);

  final TextScaler _scaler;
  final M3Type _type;

  double _line(TextStyle style) =>
      (_scaler.scale(style.fontSize!) * (style.height ?? 1.2)).ceilToDouble();

  /// A row: two lines of text, and at least 64.
  double get row {
    final text = _line(_type.baseline.bodyLarge!) +
        _line(_type.baseline.bodyMedium!) +
        16;
    return text < 64 ? 64 : text;
  }

  double get heading {
    final text = _line(_type.emphasized.titleMedium!) + 8;
    return 8 + (text < 48 ? 48 : text);
  }

  /// The autoplay row, with room for a two line explanation.
  double get autoplay {
    final text = _line(_type.emphasized.titleMedium!) +
        _line(_type.baseline.bodyMedium!) * 2 +
        8;
    return 8 + (text < 64 ? 64 : text);
  }

  /// With a line under the chip when it has an [offer] to make.
  double transition({required bool offer}) =>
      offer ? 52 + _line(_type.baseline.bodySmall!) + 4 : 52;
}

/// The picture of a song in a row, its initials where it has none.
Widget m3QueueCover(BuildContext context, Track track) {
  if (track.albumArtUrl.isEmpty) return M3InitialArt(text: track.trackName);
  final art = ImageQualityUtils.getHighResArtwork(track.albumArtUrl);
  final scheme = Theme.of(context).colorScheme;
  Widget blank(BuildContext context) => ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Icon(Icons.music_note_rounded, color: scheme.onSurfaceVariant),
      );
  if (!art.contains('://')) {
    return Image.file(
      File(art),
      fit: BoxFit.cover,
      cacheWidth: AppImageCache.thumbnailMemCache,
      errorBuilder: (_, __, ___) => M3InitialArt(text: track.trackName),
    );
  }
  return CachedNetworkImage(
    imageUrl: art,
    fit: BoxFit.cover,
    memCacheWidth: AppImageCache.thumbnailMemCache,
    memCacheHeight: AppImageCache.thumbnailMemCache,
    placeholder: (context, _) => blank(context),
    errorWidget: (_, __, ___) => M3InitialArt(text: track.trackName),
  );
}

/// A song of the queue, named "title, artist" to a screen reader, with what can
/// be done to it as actions of that one node.
class M3QueueRow extends StatelessWidget {
  const M3QueueRow({
    super.key,
    required this.track,
    required this.onTap,
    this.onMore,
    this.dragHandle,
    this.current = false,
    this.playing = false,
    this.position,
    this.onRemove,
    this.onPlayNext,
    this.onMoveUp,
    this.onMoveDown,
  });

  final Track track;
  final VoidCallback onTap;
  final VoidCallback? onMore;
  final Widget? dragHandle;
  final bool current;
  final bool playing;
  final M3RowPosition? position;
  final VoidCallback? onRemove;
  final VoidCallback? onPlayNext;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final more = onMore;
    final next = onPlayNext;
    final remove = onRemove;
    return Semantics(
      container: true,
      button: true,
      label: '${track.trackName}, ${track.artistName}',
      value: [
        if (current) playing ? 'Playing' : 'Paused',
        if (track.isExplicit) 'Explicit',
      ].join(', '),
      onTap: onTap,
      customSemanticsActions: {
        if (remove != null)
          const CustomSemanticsAction(label: 'Remove'): remove,
        if (next != null) const CustomSemanticsAction(label: 'Play next'): next,
        if (onMoveUp case final up?)
          const CustomSemanticsAction(label: 'Move up'): up,
        if (onMoveDown case final down?)
          const CustomSemanticsAction(label: 'Move down'): down,
        if (more != null)
          const CustomSemanticsAction(label: 'More options'): more,
      },
      excludeSemantics: true,
      child: M3TrackRow(
        title: track.trackName,
        subtitle: track.artistName,
        cover: m3QueueCover(context, track),
        explicit: track.isExplicit,
        current: current,
        playing: playing,
        position: position,
        onTap: onTap,
        trailing: more == null
            ? null
            : M3Press(
                onTap: more,
                semanticLabel: 'More options',
                builder: (context, pressed, states) =>
                    const Icon(Icons.more_vert_rounded),
              ),
        dragHandle: dragHandle,
        startAction: next == null
            ? null
            : M3RowAction(
                icon: Icons.queue_play_next_rounded,
                label: 'Play next',
                onCommit: next,
              ),
        endAction: remove == null
            ? null
            : M3RowAction(
                icon: Icons.delete_outline_rounded,
                label: 'Remove',
                removes: true,
                onCommit: remove,
              ),
      ),
    );
  }
}

/// The name of a section, how many songs it has, and maybe Clear.
class M3QueueHeading extends StatelessWidget {
  const M3QueueHeading(this.title, {super.key, this.count, this.onClear});

  final String title;
  final int? count;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final n = count;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              label:
                  n == null ? title : '$title, $n ${n == 1 ? 'song' : 'songs'}',
              excludeSemantics: true,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.emphasized.titleMedium!
                          .copyWith(color: scheme.onSurface),
                    ),
                  ),
                  if (n != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '$n',
                      style: type.baseline.labelLarge!
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (onClear case final clear?)
            M3Button(
              label: 'Clear',
              onPressed: clear,
              size: M3ButtonSize.extraSmall,
              variant: M3ButtonVariant.tonal,
            ),
        ],
      ),
    );
  }
}

/// The head of the autoplay section: its name, what it does, and its switch.
class M3QueueAutoplay extends StatelessWidget {
  const M3QueueAutoplay({
    super.key,
    required this.on,
    required this.finding,
    required this.onChanged,
    this.onClear,
  });

  final bool on;

  /// On, but nothing has been found yet.
  final bool finding;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 16, 0),
      // The whole row turns it, the switch is what says so.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => onChanged(!on),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Autoplay',
                      maxLines: 1,
                      style: type.emphasized.titleMedium!
                          .copyWith(color: scheme.onSurface),
                    ),
                  ),
                  Text(
                    !on
                        ? 'Off. Nothing is added after your songs.'
                        : finding
                            ? 'Finding similar songs'
                            : 'Similar songs',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type.baseline.bodyMedium!
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (onClear case final clear?) ...[
              M3Button(
                label: 'Clear',
                onPressed: clear,
                size: M3ButtonSize.extraSmall,
                variant: M3ButtonVariant.tonal,
              ),
              const SizedBox(width: 8),
            ],
            const SizedBox(width: 4),
            // 48 of touch around the 32 of the switch.
            SizedBox(
              height: kMinInteractiveDimension,
              child: Center(
                widthFactor: 1,
                child: M3Switch(
                  value: on,
                  onChanged: onChanged,
                  semanticLabel: 'Autoplay',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How the playing song will meet the next one, in one line. A tap on the chip
/// steps through off, crossfade and AutoMix, a long press opens the settings,
/// and the small glyph beside it tells the rest.
class M3QueueTransition extends StatelessWidget {
  const M3QueueTransition({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    required this.onSettings,
    this.offer,
    this.onDetails,
    this.onDismiss,
    this.onSave,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final VoidCallback onSettings;

  /// One short line under the chip.
  final String? offer;

  /// Set where there is more to know than [label] says.
  final VoidCallback? onDetails;

  /// Set while the line is an offer that can be waved away.
  final VoidCallback? onDismiss;

  /// Keeps the queue as a playlist; the button is off without it.
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final ink = on ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 16, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // The chip and what belongs to it, then the queue's own action.
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                child: M3Press(
                  onTap: onTap,
                  onLongPress: onSettings,
                  semanticLabel: 'Song transitions: ${on ? label : 'off'}',
                  stateLayerColor: ink,
                  builder: (context, pressed, states) => SizedBox(
                    height: kMinInteractiveDimension,
                    child: Center(
                      widthFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: on
                              ? scheme.secondaryContainer
                              : scheme.surfaceContainerHigh,
                          borderRadius:
                              BorderRadius.circular(M3Corners.largeIncreased),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.multiple_stop_rounded,
                                  size: 18, color: ink),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: type.baseline.labelLarge!
                                      .copyWith(color: ink),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onDetails case final details?)
                M3IconButton(
                  icon: Icons.info_outline_rounded,
                  semanticLabel: 'Transition details',
                  onPressed: details,
                ),
              if (onDismiss case final dismiss?)
                M3IconButton(
                  icon: Icons.close_rounded,
                  semanticLabel: 'Dismiss',
                  onPressed: dismiss,
                ),
                  ],
                ),
              ),
              M3IconButton(
                icon: Icons.playlist_add_rounded,
                semanticLabel: 'Save as playlist',
                onPressed: onSave,
              ),
            ],
          ),
          if (offer case final line?)
            Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type.baseline.bodySmall!
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
