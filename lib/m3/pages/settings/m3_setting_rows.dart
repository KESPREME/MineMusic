import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/m3_press.dart';
import '../../components/m3_switch.dart';
import '../../components/m3_track_row.dart' show M3RowPosition, m3RowRadius;
import '../../motion/m3_spring.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart' show M3SheetPlace;
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';

/// Rows that belong together: 4 dp apart, round outside, nearly square inside.
class M3SettingsGroup extends StatelessWidget {
  const M3SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(kM3PageSide, 0, kM3PageSide, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0) const SizedBox(height: 4),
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

/// The tonal face of one setting, shaped by its place in the group.
class M3SettingSurface extends StatelessWidget {
  const M3SettingSurface({
    super.key,
    required this.child,
    this.onTap,
    this.toggled,
    this.selected,
    this.color,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool? toggled;
  final bool? selected;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final position = M3SheetPlace.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fill = color ?? scheme.surfaceContainerHigh;
    BorderRadius radius(double pressed) =>
        m3RowRadius(position, pressed: pressed);
    Widget face(double pressed) => DecoratedBox(
          decoration:
              BoxDecoration(color: fill, borderRadius: radius(pressed)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: child,
          ),
        );
    if (onTap == null) return MergeSemantics(child: face(0));
    return M3Press(
      onTap: onTap,
      toggled: toggled,
      selected: selected,
      semanticLabel: semanticLabel,
      stateLayerShape: (p) => RoundedRectangleBorder(borderRadius: radius(p)),
      builder: (context, pressed, _) => face(pressed),
    );
  }
}

/// A coloured shape behind a category's icon.
class M3TonalIcon extends StatelessWidget {
  const M3TonalIcon(this.icon, {super.key, this.tone = 0});

  final IconData icon;

  /// Which of three tones and shapes.
  final int tone;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final (fill, ink, shape) = switch (tone % 3) {
      0 => (s.primaryContainer, s.onPrimaryContainer, M3Shapes.cookie9Sided),
      1 => (s.secondaryContainer, s.onSecondaryContainer, M3Shapes.square),
      _ => (s.tertiaryContainer, s.onTertiaryContainer, M3Shapes.softBurst),
    };
    return DecoratedBox(
      decoration:
          ShapeDecoration(color: fill, shape: M3ShapeBorder(shape)),
      child: SizedBox.square(
          dimension: 40, child: Icon(icon, size: 20, color: ink)),
    );
  }
}

/// A title, maybe a line under it, and something at the end.
class M3SettingRow extends StatelessWidget {
  const M3SettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.leading,
    this.trailing,
    this.onTap,
    this.toggled,
    this.selected,
    this.color,
    this.ink,
  });

  final String title;
  final String? subtitle;

  /// What it is set to, under the title so large text has room.
  final String? value;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool? toggled;
  final bool? selected;
  final Color? color;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final main = ink ?? scheme.onSurface;
    final quiet = ink ?? scheme.onSurfaceVariant;
    Text line(String text, Color c) =>
        Text(text, style: type.baseline.bodyMedium!.copyWith(color: c));
    return M3SettingSurface(
      onTap: onTap,
      toggled: toggled,
      selected: selected,
      color: color,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
        child: Row(
          children: [
            if (leading case final start?) ...[
              start,
              const SizedBox(width: 16),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: type.baseline.bodyLarge!.copyWith(color: main)),
                  if (subtitle case final s?) line(s, quiet),
                  if (value case final v? when v.isNotEmpty)
                    line(v, ink ?? scheme.primary),
                ],
              ),
            ),
            if (trailing case final end?) ...[
              const SizedBox(width: 12),
              end,
            ],
          ],
        ),
      ),
    );
  }
}

/// An on or off setting. The whole row switches it.
class M3SettingSwitch extends StatelessWidget {
  const M3SettingSwitch({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => M3SettingRow(
        title: title,
        subtitle: subtitle,
        leading: leading,
        toggled: value,
        onTap: onChanged == null
            ? null
            : () {
                M3Haptics.toggle(!value);
                onChanged!(!value);
              },
        trailing: ExcludeSemantics(
          child: M3Switch(
              value: value, onChanged: onChanged, semanticLabel: title),
        ),
      );
}

/// A title over a control of its own, such as a choice of a few.
class M3SettingBlock extends StatelessWidget {
  const M3SettingBlock({
    super.key,
    required this.title,
    this.detail,
    required this.child,
  });

  final String title;
  final String? detail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final position = M3SheetPlace.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: m3RowRadius(position)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: type.baseline.bodyLarge!
                          .copyWith(color: scheme.onSurface)),
                  if (detail case final d?)
                    Text(d,
                        style: type.baseline.bodyMedium!
                            .copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// Where a search result leads: scrolls into view and marks itself once.
class M3SettingAnchor extends StatefulWidget {
  M3SettingAnchor({required this.id, this.marked = false, required this.child})
      : super(key: ValueKey<String>('setting_$id'));

  final String id;
  final bool marked;
  final Widget child;

  @override
  State<M3SettingAnchor> createState() => M3SettingAnchorState();
}

class M3SettingAnchorState extends State<M3SettingAnchor>
    with SingleTickerProviderStateMixin {
  M3Spring? _mark;
  Timer? _hold;

  /// How strongly the row is marked now.
  double get markStrength => _mark?.value ?? 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.marked || _mark != null) return;
    _mark = M3Spring(vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  void _show() {
    if (!mounted) return;
    final motion = M3Motion.of(context);
    Scrollable.ensureVisible(context,
        alignment: 0.5,
        duration: motion.reduced ? Duration.zero : M3Motion.pictureIn * 2);
    if (motion.reduced) {
      _mark!.jumpTo(1);
    } else {
      _mark!.animateTo(1, motion.effectsSlow);
    }
    _hold = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      motion.reduced
          ? _mark!.jumpTo(0)
          : _mark!.animateTo(0, motion.effectsSlow);
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    _mark?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mark = _mark;
    if (mark == null) return widget.child;
    return CustomPaint(
      foregroundPainter: _Mark(
        mark,
        Theme.of(context).colorScheme.primary,
        m3RowRadius(M3SheetPlace.of(context)),
      ),
      child: widget.child,
    );
  }
}

class _Mark extends CustomPainter {
  _Mark(this.mark, this.color, this.radius) : super(repaint: mark);

  final M3Spring mark;
  final Color color;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final s = mark.value.clamp(0.0, 1.0);
    if (s <= 0) return;
    canvas.drawRRect(radius.toRRect(Offset.zero & size),
        Paint()..color = color.withValues(alpha: 0.24 * s));
  }

  @override
  bool shouldRepaint(_Mark old) =>
      old.color != color || old.radius != radius;
}
