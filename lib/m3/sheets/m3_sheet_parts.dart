import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/navigation/sheet_stack.dart';
import '../../providers/music_provider.dart';
import '../../widgets/fallback_network_image.dart';
import '../components/m3_dialog.dart';
import '../components/m3_press.dart';
import '../components/m3_sheet.dart';
import '../components/m3_snack.dart';
import '../components/m3_tone.dart';
import '../components/m3_track_row.dart' show M3RowPosition, m3RowRadius;
import '../motion/m3_spring_builder.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';

/// The player is drawn over the whole app, so what is asked for from it opens
/// on its own navigator. Anywhere else the root one, over the nav bar.
bool m3OnRoot(BuildContext context) => !identical(
      Navigator.of(context),
      context.read<MusicProvider>().playerNavigatorKey.currentState,
    );

/// [showM3Sheet] on the right navigator for [context].
Future<T?> openM3Sheet<T>(
  BuildContext context, {
  required M3SheetBuilder builder,
  required String label,
  bool expandable = false,
  double initialFraction = 0.6,
  bool folds = false,
}) =>
    showM3Sheet<T>(
      context: context,
      builder: builder,
      label: label,
      expandable: expandable,
      initialFraction: initialFraction,
      folds: folds,
      useRootNavigator: m3OnRoot(context),
    );

/// [showM3Dialog] on the right navigator for [context].
Future<T?> openM3Dialog<T>(BuildContext context,
        {required WidgetBuilder builder}) =>
    showM3Dialog<T>(
      context: context,
      builder: builder,
      useRootNavigator: m3OnRoot(context),
    );

/// Says [message] from the navigator of [context], which is still there once
/// the sheet that asked for it has gone. Take it before anything closes.
void Function(String message, {VoidCallback? onUndo}) m3Teller(
    BuildContext context) {
  final host = Navigator.of(context).context;
  return (message, {onUndo}) {
    if (host.mounted) showM3Snack(host, message: message, onUndo: onUndo);
  };
}

/// The picture of a cover address, a file on this phone or a link.
ImageProvider? m3CoverProvider(String url) {
  if (url.isEmpty) return null;
  if (url.startsWith('file:')) return FileImage(File.fromUri(Uri.parse(url)));
  if (!url.contains('://')) return FileImage(File(url));
  return FallbackNetworkImage.providerFor(url);
}

/// The title of a sheet, with a quieter line under it.
class M3SheetHeading extends StatelessWidget {
  const M3SheetHeading(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(24, 0, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: type.emphasized.titleLarge!
                        .copyWith(color: scheme.onSurface),
                  ),
                ),
                if (subtitle case final line?)
                  Text(
                    line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type.baseline.bodyMedium!
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (trailing case final end?) end,
        ],
      ),
    );
  }
}

/// Rows that belong together: 4 dp apart, round outside, nearly square inside.
class M3SheetGroup extends StatelessWidget {
  const M3SheetGroup({super.key, required this.children});

  static const double gap = 4;

  /// [M3SheetRow]s.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0) const SizedBox(height: gap),
              M3SheetPlace(
                key: child.key,
                position: M3RowPosition.of(i, children.length),
                child: child,
              ),
            ],
          ],
        ),
      );
}

/// Where a row sits in its group. A row on its own is round all over.
class M3SheetPlace extends InheritedWidget {
  const M3SheetPlace(
      {super.key, required this.position, required super.child});

  final M3RowPosition position;

  static M3RowPosition of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<M3SheetPlace>()?.position ??
      M3RowPosition.single;

  @override
  bool updateShouldNotify(M3SheetPlace old) => position != old.position;
}

/// One row of an [M3SheetGroup].
class M3SheetRow extends StatelessWidget {
  const M3SheetRow({
    super.key,
    this.icon,
    this.leading,
    required this.label,
    this.detail,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.active = false,
    this.danger = false,
    this.dimmed = false,
    this.toggled,
    this.selected,
    this.semanticLabel,
  });

  final IconData? icon;

  /// Takes the place of [icon].
  final Widget? leading;
  final String label;

  /// A short value on the same line, such as the album's name.
  final String? detail;
  final String? subtitle;
  final Widget? trailing;

  /// Null for a row that is only read, or cannot be used.
  final VoidCallback? onTap;

  /// The one in use: filled and round all over.
  final bool active;
  final bool danger;
  final bool dimmed;
  final bool? toggled;
  final bool? selected;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final position = M3SheetPlace.of(context);
    final scheme = Theme.of(context).colorScheme;
    return M3SpringBuilder(
      target: active ? 1 : 0,
      builder: (context, shape, _) => M3SpringBuilder(
        target: active ? 1 : 0,
        spring: (m) => m.effectsDefault,
        builder: (context, tint, _) {
          final rest =
              danger ? scheme.errorContainer : scheme.surfaceContainerHigh;
          final fill = Color.lerp(rest, scheme.secondaryContainer, tint)!;
          final ink = active
              ? scheme.onSecondaryContainer
              : danger
                  ? scheme.onErrorContainer
                  : scheme.onSurface;
          BorderRadius radius(double pressed) => m3RowRadius(position,
              detached: shape, pressed: pressed);
          // Only read, so no button for a screen reader.
          if (onTap == null && !active && !dimmed) {
            return MergeSemantics(
              child: DecoratedBox(
                decoration:
                    BoxDecoration(color: fill, borderRadius: radius(0)),
                child: _content(context, fill, ink),
              ),
            );
          }
          return M3Press(
            onTap: onTap == null ? null : () => tapSheetRow(context, onTap!),
            toggled: toggled,
            selected: selected ?? (active ? true : null),
            semanticLabel: semanticLabel,
            stateLayerColor: ink,
            stateLayerShape: (pressed) =>
                RoundedRectangleBorder(borderRadius: radius(pressed)),
            builder: (context, pressed, states) => DecoratedBox(
              decoration:
                  BoxDecoration(color: fill, borderRadius: radius(pressed)),
              child: _content(context, fill, ink),
            ),
          );
        },
      ),
    );
  }

  Widget _content(BuildContext context, Color fill, Color ink) {
    final type = M3Type.of(context);
    final scheme = Theme.of(context).colorScheme;
    final faded = dimmed ? m3DisabledContent(scheme) : ink;
    final quiet = dimmed ? faded : m3QuietOn(fill, ink);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
        child: Row(
          children: [
            if (leading ?? (icon == null ? null : Icon(icon, color: faded))
                case final start?) ...[
              IconTheme.merge(data: IconThemeData(color: faded), child: start),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (active ? type.emphasized : type.baseline)
                        .bodyLarge!
                        .copyWith(color: faded),
                  ),
                  if (subtitle case final line?)
                    Text(
                      line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          type.baseline.bodySmall!.copyWith(color: quiet),
                    ),
                ],
              ),
            ),
            if (detail case final value?) ...[
              const SizedBox(width: 12),
              // Capped, so that the label keeps most of the line.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.baseline.bodyMedium!.copyWith(color: quiet),
                ),
              ),
            ],
            if (trailing case final end?) ...[
              const SizedBox(width: 12),
              IconTheme.merge(data: IconThemeData(color: faded), child: end),
            ],
          ],
        ),
      ),
    );
  }
}

/// The sheet's scroll view: the drag on it moves the sheet first.
class M3SheetScroll extends StatelessWidget {
  const M3SheetScroll(
      {super.key, required this.controller, required this.children});

  final ScrollController? controller;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.only(bottom: M3Corners.small),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
}
