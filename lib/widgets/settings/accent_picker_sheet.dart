// lib/widgets/settings/accent_picker_sheet.dart
//
// Any accent colour: a hue and saturation field, a brightness bar and a hex
// box, all showing the same colour, with what it will look like above them.
// Nothing changes in the app until "Use colour".

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/accent_controller.dart';
import '../../theme/app_font.dart';
import '../../theme/glass_theme.dart';
import 'settings_sheet.dart';
import 'settings_style.dart';

Future<void> showAccentPicker(BuildContext context) async {
  HapticFeedback.lightImpact();
  final controller = context.read<AccentController>();
  final picked = await showSettingsSheet<Color>(
    context,
    // A downward drag belongs to the colour field, not to the sheet.
    draggable: false,
    builder: (_) => AccentPickerSheet(initial: controller.accent),
  );
  if (picked == null) return;
  await controller.setAlbumAdaptive(false);
  await controller.setCustomColor(picked);
}

class AccentPickerSheet extends StatefulWidget {
  const AccentPickerSheet({super.key, required this.initial});

  final Color initial;

  /// The darkest the brightness bar goes: below this an accent disappears on
  /// black. The hex box still takes anything.
  static const double minValue = 0.35;

  @override
  State<AccentPickerSheet> createState() => _AccentPickerSheetState();
}

class _AccentPickerSheetState extends State<AccentPickerSheet> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hex =
      TextEditingController(text: _hexOf(widget.initial));

  static String _hexOf(Color c) => (c.toARGB32() & 0xFFFFFF)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _set(HSVColor next) {
    setState(() => _hsv = next);
    _hex.text = _hexOf(next.toColor());
  }

  void _typed(String text) {
    final color = AccentController.tryParseHex(text);
    if (color == null) return;
    setState(() => _hsv = HSVColor.fromColor(color.withValues(alpha: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    final onColor = GlassTheme.onAccent(color);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Accent colour',
          style: AppFont.style(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4),
        ),
        const SizedBox(height: 14),
        // What it will look like.
        ExcludeSemantics(
          child: Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(24)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_arrow_rounded, color: onColor, size: 20),
                    const SizedBox(width: 4),
                    Text('Play',
                        style: AppFont.style(
                            color: onColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Now playing',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                      color: color, fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              Icon(Icons.favorite_rounded, color: color),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _HueField(hsv: _hsv, onChanged: _set),
        const SizedBox(height: 14),
        _ValueBar(hsv: _hsv, onChanged: _set),
        const SizedBox(height: 14),
        TextField(
          controller: _hex,
          onChanged: _typed,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
            LengthLimitingTextInputFormatter(9),
          ],
          style: SettingsStyle.title(),
          decoration: InputDecoration(
            prefixText: 'Hex   # ',
            prefixStyle:
                SettingsStyle.title().copyWith(color: SettingsStyle.secondary),
            filled: true,
            fillColor: SettingsStyle.fill,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50)),
                child: Text('Cancel', style: SettingsStyle.title()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, color),
                style: FilledButton.styleFrom(
                    backgroundColor: color,
                    foregroundColor: onColor,
                    minimumSize: const Size.fromHeight(50)),
                child: Text('Use colour',
                    maxLines: 1,
                    style: SettingsStyle.title().copyWith(color: onColor)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Hue across, saturation up.
class _HueField extends StatelessWidget {
  const _HueField({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      slider: true,
      label: 'Hue',
      value: '${hsv.hue.round()} degrees',
      increasedValue: '${(hsv.hue + 15).round() % 360} degrees',
      decreasedValue: '${(hsv.hue - 15).round() % 360} degrees',
      onIncrease: () => onChanged(hsv.withHue((hsv.hue + 15) % 360)),
      onDecrease: () => onChanged(hsv.withHue((hsv.hue - 15) % 360)),
      child: SizedBox(
        height: 168,
        child: LayoutBuilder(
          builder: (context, box) {
            void at(Offset p) {
              final x = (p.dx / box.maxWidth).clamp(0.0, 1.0);
              final y = (p.dy / box.maxHeight).clamp(0.0, 1.0);
              onChanged(hsv.withHue(x * 359.9).withSaturation(1 - y));
            }

            return GestureDetector(
              key: const ValueKey('accent_hue_field'),
              onPanDown: (d) => at(d.localPosition),
              onPanUpdate: (d) => at(d.localPosition),
              child: CustomPaint(
                size: Size.infinite,
                painter: _HuePainter(hsv),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HuePainter extends CustomPainter {
  _HuePainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(16));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: [
          for (var h = 0; h <= 360; h += 60)
            HSVColor.fromAHSV(1, h % 360.0, 1, hsv.value).toColor(),
        ]).createShader(rect),
    );
    final grey = HSVColor.fromAHSV(1, 0, 0, hsv.value).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [grey.withValues(alpha: 0), grey],
        ).createShader(rect),
    );
    canvas.restore();
    final at = Offset(
      (hsv.hue / 360 * size.width).clamp(10.0, size.width - 10),
      ((1 - hsv.saturation) * size.height).clamp(10.0, size.height - 10),
    );
    _knob(canvas, at, hsv.toColor());
  }

  @override
  bool shouldRepaint(_HuePainter old) => old.hsv != hsv;
}

class _ValueBar extends StatelessWidget {
  const _ValueBar({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    const min = AccentPickerSheet.minValue;
    HSVColor step(double by) =>
        hsv.withValue((hsv.value + by).clamp(min, 1.0));
    return Semantics(
      slider: true,
      label: 'Brightness',
      value: '${(hsv.value * 100).round()} %',
      increasedValue: '${(step(0.05).value * 100).round()} %',
      decreasedValue: '${(step(-0.05).value * 100).round()} %',
      onIncrease: () => onChanged(step(0.05)),
      onDecrease: () => onChanged(step(-0.05)),
      child: SizedBox(
        height: 36,
        child: LayoutBuilder(
          builder: (context, box) {
            void at(Offset p) {
              final x = (p.dx / box.maxWidth).clamp(0.0, 1.0);
              onChanged(hsv.withValue(min + (1 - min) * x));
            }

            return GestureDetector(
              key: const ValueKey('accent_brightness'),
              onHorizontalDragDown: (d) => at(d.localPosition),
              onHorizontalDragUpdate: (d) => at(d.localPosition),
              child: CustomPaint(size: Size.infinite, painter: _BarPainter(hsv)),
            );
          },
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    const min = AccentPickerSheet.minValue;
    final track = Rect.fromLTWH(0, size.height / 2 - 7, size.width, 14);
    canvas.drawRRect(
      RRect.fromRectAndRadius(track, const Radius.circular(7)),
      Paint()
        ..shader = LinearGradient(colors: [
          hsv.withValue(min).toColor(),
          hsv.withValue(1).toColor(),
        ]).createShader(track),
    );
    final x = ((hsv.value - min) / (1 - min)).clamp(0.0, 1.0) * size.width;
    _knob(canvas, Offset(x.clamp(12.0, size.width - 12), size.height / 2),
        hsv.toColor());
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.hsv != hsv;
}

void _knob(Canvas canvas, Offset at, Color colour) {
  canvas.drawCircle(at, 12,
      Paint()..color = Colors.black.withValues(alpha: 0.3));
  canvas.drawCircle(at, 10, Paint()..color = Colors.white);
  canvas.drawCircle(at, 7, Paint()..color = colour);
}
