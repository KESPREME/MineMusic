// lib/widgets/settings/items/theme_choice.dart
//
// The two themes as two pictures: a floating glass bar over colour, or solid
// Material surfaces. A choice, not a switch whose "on" nobody can guess.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/tokens/motion.dart';
import '../../home_sections.dart' show PressableScale;
import '../settings_style.dart';

class ThemeChoice extends StatelessWidget {
  const ThemeChoice({
    super.key,
    required this.materialYou,
    required this.onChanged,
  });

  final bool materialYou;

  /// Called only when the other theme is picked.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _Card(
            name: 'Liquid Glass',
            glass: true,
            selected: !materialYou,
            onTap: onChanged,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _Card(
            name: 'Material You',
            glass: false,
            selected: materialYou,
            onTap: onChanged,
          ),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.name,
    required this.glass,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final bool glass;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    void pick() {
      if (selected) return;
      HapticFeedback.selectionClick();
      onTap();
    }

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '$name theme',
      onTap: pick,
      excludeSemantics: true,
      child: PressableScale(
        onTap: pick,
        child: Column(
          children: [
            AnimatedContainer(
              duration: Motion.resolve(context, Motion.normal),
              curve: Motion.standard,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                    color: selected ? accent : Colors.transparent, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: const Size(double.infinity, 84),
                    painter: _ThemePainter(glass: glass, accent: accent),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: SettingsStyle.detail().copyWith(
                color: selected ? Colors.white : SettingsStyle.secondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemePainter extends CustomPainter {
  _ThemePainter({required this.glass, required this.accent});

  final bool glass;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final paint = Paint();
    void box(double l, double t, double bw, double bh, double r, Color c) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(l, t, bw, bh), Radius.circular(r)),
          paint
            ..shader = null
            ..color = c,
        );

    if (glass) {
      canvas.drawRect(rect, paint..color = const Color(0xFF17151D));
      canvas.drawRect(
        rect,
        paint
          ..shader = RadialGradient(colors: [
            accent.withValues(alpha: 0.6),
            accent.withValues(alpha: 0),
          ]).createShader(
              Rect.fromCircle(center: const Offset(0, 0), radius: w * 0.9)),
      );
      box(10, 12, w * 0.5, 8, 4, const Color(0xCCFFFFFF));
      box(10, 26, w * 0.32, 6, 3, const Color(0x52FFFFFF));
      // A floating bar with a bright rim, over what is behind it.
      box(10, h - 50, 22, 22, 6, accent.withValues(alpha: 0.75));
      final pill = RRect.fromRectAndRadius(
          Rect.fromLTWH(8, h - 34, w - 16, 26), const Radius.circular(13));
      canvas.drawRRect(pill, paint..color = const Color(0x26FFFFFF));
      canvas.drawRRect(
        pill.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xB3FFFFFF),
              Color(0x12FFFFFF),
              Color(0x66FFFFFF)
            ],
          ).createShader(pill.outerRect),
      );
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(
          Offset(8 + (w - 16) * (i + 0.5) / 3, h - 21),
          4,
          paint
            ..shader = null
            ..color = i == 0 ? accent : const Color(0x99FFFFFF),
        );
      }
    } else {
      final surface = Color.lerp(const Color(0xFF141218), accent, 0.05)!;
      final container = Color.lerp(const Color(0xFF211F26), accent, 0.14)!;
      canvas.drawRect(rect, paint..color = surface);
      box(10, 12, w * 0.5, 8, 4, const Color(0xCCFFFFFF));
      box(10, 28, (w - 26) / 2, 20, 8, container);
      box(16 + (w - 26) / 2, 28, (w - 26) / 2, 20, 8, container);
      // A solid navigation bar with its indicator pill.
      box(0, h - 26, w, 26, 0, container);
      for (var i = 0; i < 3; i++) {
        final x = w * (i + 0.5) / 3;
        if (i == 0) {
          box(x - 14, h - 20, 28, 14, 7,
              Color.lerp(container, accent, 0.45)!);
        }
        canvas.drawCircle(Offset(x, h - 13), 3.5,
            paint..color = const Color(0xCCFFFFFF));
      }
    }
  }

  @override
  bool shouldRepaint(_ThemePainter old) =>
      old.glass != glass || old.accent != accent;
}
