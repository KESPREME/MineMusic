import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../core/test_environment.dart';
import '../../../providers/accent_controller.dart';
import '../../../providers/theme_provider.dart';
import '../../../theme/app_font.dart';
import '../../../widgets/settings/accent_swatches.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_connected_group.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_press.dart';
import '../../components/m3_slider.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_type.dart';
import 'm3_setting_rows.dart';

/// Two to four choices side by side.
class M3Choice<T> extends StatelessWidget {
  const M3Choice({
    super.key,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  final T selected;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => M3ConnectedGroup<T>(
        segments: [
          for (final (value, label) in options)
            M3Segment(value: value, label: label),
        ],
        selected: {selected},
        onChanged: (s) => onChanged(s.first),
      );
}

/// The two looks, each as a small picture drawn from the colours in use.
class M3ThemeChoice extends StatelessWidget {
  const M3ThemeChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final materialYou =
        context.select<ThemeProvider, bool>((t) => t.isMaterialYou);
    Widget card(bool glass, String name) => Expanded(
          child: _LookCard(
            name: name,
            glass: glass,
            selected: materialYou != glass,
            onTap: () => context.read<ThemeProvider>().toggleTheme(),
          ),
        );
    return M3SettingBlock(
      title: 'Theme',
      detail: materialYou
          ? 'Material You: solid surfaces, easy on the battery'
          : 'Liquid Glass: translucent bars over the artwork',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          card(true, 'Liquid Glass'),
          const SizedBox(width: 12),
          card(false, 'Material You'),
        ],
      ),
    );
  }
}

class _LookCard extends StatelessWidget {
  const _LookCard({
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
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return M3Press(
      onTap: selected ? () {} : onTap,
      selected: selected,
      semanticLabel: '$name theme',
      stateLayerShape: (_) => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(M3Corners.large)),
      builder: (context, pressed, _) => Column(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(M3Corners.large),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(M3Corners.medium),
              child: CustomPaint(
                size: const Size(double.infinity, 84),
                painter: _LookPainter(glass: glass, scheme: scheme),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            name,
            textAlign: TextAlign.center,
            style: (selected ? type.emphasized : type.baseline)
                .labelLarge!
                .copyWith(color: scheme.onSurface),
          ),
        ],
      ),
    );
  }
}

class _LookPainter extends CustomPainter {
  _LookPainter({required this.glass, required this.scheme});

  final bool glass;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    void box(Rect r, double radius, Color c) => canvas.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(radius)),
        Paint()..color = c);
    box(Offset.zero & size, 0, scheme.surface);
    if (glass) {
      canvas.drawCircle(Offset.zero, w * 0.6,
          Paint()..color = scheme.primary.withValues(alpha: 0.35));
    }
    box(Rect.fromLTWH(10, 12, w * 0.5, 8), 4, scheme.onSurface);
    if (glass) {
      // A floating bar with a rim, over what is behind it.
      final bar = RRect.fromRectAndRadius(
          Rect.fromLTWH(8, h - 34, w - 16, 26), const Radius.circular(13));
      canvas.drawRRect(
          bar, Paint()..color = scheme.onSurface.withValues(alpha: 0.16));
      canvas.drawRRect(
          bar.deflate(0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = scheme.onSurface.withValues(alpha: 0.5));
    } else {
      final half = (w - 26) / 2;
      box(Rect.fromLTWH(10, 28, half, 20), 8, scheme.primaryContainer);
      box(Rect.fromLTWH(16 + half, 28, half, 20), 8,
          scheme.secondaryContainer);
      box(Rect.fromLTWH(0, h - 26, w, 26), 0, scheme.surfaceContainer);
      box(Rect.fromLTWH(w / 6 - 14, h - 20, 28, 14), 7,
          scheme.secondaryContainer);
    }
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
          Offset(8 + (w - 16) * (i + 0.5) / 3, h - (glass ? 21 : 13)),
          3.5,
          Paint()..color = i == 0 ? scheme.primary : scheme.onSurfaceVariant);
    }
  }

  @override
  bool shouldRepaint(_LookPainter old) =>
      old.glass != glass || old.scheme != scheme;
}

const List<AccentPreset> _presets = [
  AccentPreset.peach,
  AccentPreset.amber,
  AccentPreset.rose,
  AccentPreset.ice,
  AccentPreset.mint,
  AccentPreset.violet,
];

class M3AccentItem extends StatelessWidget {
  const M3AccentItem({super.key});

  @override
  Widget build(BuildContext context) {
    final (preset, adaptive, accent) = context
        .select<AccentController, (AccentPreset, bool, Color)>(
            (c) => (c.preset, c.isAlbumAdaptive, c.accent));
    final controller = context.read<AccentController>();
    final scheme = Theme.of(context).colorScheme;
    final custom = preset == AccentPreset.custom;

    Widget swatch(String label, Color fill, bool selected, IconData? icon,
            VoidCallback onTap) =>
        M3Press(
          onTap: onTap,
          selected: selected,
          semanticLabel: label,
          builder: (context, pressed, _) => Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(
                  selected ? M3Corners.medium : M3Corners.extraLarge),
              border: Border.all(color: scheme.outline),
            ),
            child: selected || icon != null
                ? Icon(selected ? Icons.check_rounded : icon,
                    size: 18,
                    color: ThemeData.estimateBrightnessForColor(fill) ==
                            Brightness.dark
                        ? scheme.surfaceBright
                        : scheme.shadow)
                : null,
          ),
        );

    return M3SettingBlock(
      title: 'Accent colour',
      detail: adaptive
          ? 'Following the album art'
          : custom
              ? 'Custom #${_hex(accent)}'
              : AccentSwatches.nameOf(preset),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final p in _presets)
            swatch(
              '${AccentSwatches.nameOf(p)} accent',
              AccentColors.of(p),
              preset == p && !adaptive,
              null,
              () => AccentSwatches.pick(controller, p),
            ),
          swatch(
            'Custom accent colour',
            custom && !adaptive ? accent : scheme.surfaceContainerHighest,
            custom && !adaptive,
            Icons.add_rounded,
            () => showM3AccentSheet(context),
          ),
        ],
      ),
    );
  }
}

String _hex(Color c) => (c.toARGB32() & 0xFFFFFF)
    .toRadixString(16)
    .padLeft(6, '0')
    .toUpperCase();

/// Any accent colour. Nothing changes until "Use colour".
Future<void> showM3AccentSheet(BuildContext context) async {
  final controller = context.read<AccentController>();
  final picked = await openM3Sheet<Color>(
    context,
    label: 'Accent colour',
    builder: (_, scroll) => _AccentSheet(controller.accent, scroll),
  );
  if (picked == null) return;
  await controller.setAlbumAdaptive(false);
  await controller.setCustomColor(picked);
}

class _AccentSheet extends StatefulWidget {
  const _AccentSheet(this.initial, this.scroll);

  final Color initial;
  final ScrollController scroll;

  @override
  State<_AccentSheet> createState() => _AccentSheetState();
}

class _AccentSheetState extends State<_AccentSheet> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _text =
      TextEditingController(text: _hex(widget.initial));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(HSVColor next) {
    setState(() => _hsv = next);
    _text.text = _hex(next.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    final scheme = Theme.of(context).colorScheme;
    Widget slider(String label, double value, double min, double max,
            ValueChanged<double> onChanged) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: M3Slider(
            value: value,
            min: min,
            max: max,
            onChanged: onChanged,
            semanticLabel: label,
            format: (v) => max > 1 ? '${v.round()}' : '${(v * 100).round()}%',
          ),
        );
    return M3SheetScroll(
      controller: widget.scroll,
      children: [
        const M3SheetHeading('Accent colour'),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Container(
            height: 48,
            decoration: ShapeDecoration(
                color: color, shape: const StadiumBorder()),
          ),
        ),
        slider('Hue', _hsv.hue, 0, 359, (v) => _set(_hsv.withHue(v))),
        slider('Saturation', _hsv.saturation, 0, 1,
            (v) => _set(_hsv.withSaturation(v))),
        // Darker than this an accent disappears on black.
        slider('Brightness', _hsv.value.clamp(0.35, 1.0), 0.35, 1,
            (v) => _set(_hsv.withValue(v))),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: TextField(
            controller: _text,
            autocorrect: false,
            style: TextStyle(color: scheme.onSurface),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(9),
            ],
            decoration: const InputDecoration(prefixText: '# ', labelText: 'Hex'),
            onChanged: (text) {
              final c = AccentController.tryParseHex(text);
              if (c != null) {
                setState(
                    () => _hsv = HSVColor.fromColor(c.withValues(alpha: 1)));
              }
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              M3Button(
                label: 'Cancel',
                variant: M3ButtonVariant.text,
                onPressed: () => Navigator.pop(context),
              ),
              M3Button(
                  label: 'Use colour',
                  onPressed: () => Navigator.pop(context, color)),
            ],
          ),
        ),
      ],
    );
  }
}

String m3WeightLabel(int delta) => switch (delta) {
      < 0 => 'Lighter',
      > 0 => 'Bolder',
      _ => 'Default',
    };

class M3FontItem extends StatelessWidget {
  const M3FontItem({super.key});

  @override
  Widget build(BuildContext context) {
    final chosen = context.select<ThemeProvider, String>((t) => t.fontFamily);
    return M3SettingRow(
      title: 'Font',
      value: chosen == AppFont.defaultFamily ? kM3FontFamily : chosen,
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => openM3Sheet<void>(
        context,
        label: 'Font',
        expandable: true,
        builder: (_, scroll) => _FontSheet(scroll),
      ),
    );
  }
}

class _FontSheet extends StatefulWidget {
  const _FontSheet(this.scroll);

  final ScrollController scroll;

  @override
  State<_FontSheet> createState() => _FontSheetState();
}

class _FontSheetState extends State<_FontSheet> {
  String? _loading;
  String? _failed;

  /// Each family in its own face; widget tests download nothing.
  TextStyle _face(String family, TextStyle base) {
    if (family == AppFont.defaultFamily) {
      return base.copyWith(fontFamily: kM3FontFamily);
    }
    return TestEnvironment.isTesting
        ? base
        : GoogleFonts.getFont(family, textStyle: base);
  }

  Future<void> _pick(ThemeProvider theme, String family) async {
    if (_loading != null || family == theme.fontFamily) return;
    M3Haptics.step();
    setState(() {
      _loading = family;
      _failed = null;
    });
    final ok = await theme.setFontFamily(family);
    if (!mounted) return;
    setState(() {
      _loading = null;
      _failed = ok ? null : family;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final type = M3Type.of(context);
    return M3SheetScroll(
      controller: widget.scroll,
      children: [
        M3SheetHeading(
          'Font',
          subtitle: _failed == null
              ? null
              : "Couldn't download $_failed. Check your connection and try again.",
        ),
        M3SheetGroup(
          children: [
            for (final f in AppFont.families)
              M3SheetRow(
                key: ValueKey('font_${f.name}'),
                leading: Text('Aa',
                    style: _face(f.name, type.baseline.titleLarge!)),
                label: f.name == AppFont.defaultFamily ? kM3FontFamily : f.name,
                subtitle: f.note,
                active: f.name == theme.fontFamily,
                trailing: f.name == _loading
                    ? const M3LoadingIndicator(size: 24)
                    : f.name == theme.fontFamily
                        ? const Icon(Icons.check_rounded)
                        : null,
                onTap: () => _pick(theme, f.name),
              ),
          ],
        ),
      ],
    );
  }
}
