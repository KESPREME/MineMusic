// lib/widgets/settings/items/appearance_items.dart
//
// The settings on the Appearance page.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../design/glass/chrome_glass.dart';
import '../../../providers/accent_controller.dart';
import '../../../providers/theme_provider.dart';
import '../accent_swatches.dart';
import '../font_picker_sheet.dart';
import '../settings_rows.dart';
import '../settings_segmented.dart';
import 'theme_choice.dart';

class ThemeItem extends StatelessWidget {
  const ThemeItem({super.key});

  @override
  Widget build(BuildContext context) {
    final materialYou =
        context.select<ThemeProvider, bool>((t) => t.isMaterialYou);
    return SettingsBlock(
      title: 'Theme',
      detail: materialYou
          ? 'Material You: solid surfaces, easy on the battery'
          : 'Liquid Glass: translucent bars over the artwork',
      child: ThemeChoice(
        materialYou: materialYou,
        onChanged: () => context.read<ThemeProvider>().toggleTheme(),
      ),
    );
  }
}

class AccentItem extends StatelessWidget {
  const AccentItem({super.key});

  @override
  Widget build(BuildContext context) {
    final line = context.select<AccentController, String>((c) {
      if (c.isAlbumAdaptive) return 'Following the album art';
      if (c.preset != AccentPreset.custom) {
        return AccentSwatches.nameOf(c.preset);
      }
      final hex = (c.accent.toARGB32() & 0xFFFFFF)
          .toRadixString(16)
          .padLeft(6, '0')
          .toUpperCase();
      return 'Custom #$hex';
    });
    return SettingsBlock(
      title: 'Accent colour',
      detail: line,
      child: const AccentSwatches(),
    );
  }
}

class AdaptiveAccentItem extends StatelessWidget {
  const AdaptiveAccentItem({super.key});

  @override
  Widget build(BuildContext context) {
    final on =
        context.select<AccentController, bool>((c) => c.isAlbumAdaptive);
    return SettingsSwitchRow(
      title: 'Match album art',
      subtitle: "The accent follows the playing song's artwork",
      value: on,
      onChanged: context.read<AccentController>().setAlbumAdaptive,
    );
  }
}

class DynamicColourItem extends StatelessWidget {
  const DynamicColourItem({super.key});

  @override
  Widget build(BuildContext context) {
    final on = context
        .select<ThemeProvider, bool>((t) => t.isDynamicColorEnabled);
    return SettingsSwitchRow(
      title: 'Dynamic colours',
      subtitle: 'For the Material You theme',
      value: on,
      onChanged: context.read<ThemeProvider>().setDynamicColorEnabled,
    );
  }
}

class PureBlackItem extends StatelessWidget {
  const PureBlackItem({super.key});

  @override
  Widget build(BuildContext context) {
    final on = context.select<ThemeProvider, bool>((t) => t.isAmoled);
    return SettingsSwitchRow(
      title: 'Pure black',
      subtitle: on
          ? 'True black, saves power on OLED screens'
          : 'Backgrounds follow the album art',
      value: on,
      onChanged: context.read<ThemeProvider>().setAmoled,
    );
  }
}

class GlassRenderingItem extends StatelessWidget {
  const GlassRenderingItem({super.key});

  @override
  Widget build(BuildContext context) {
    final (chosen, amoled) = context
        .select<ThemeProvider, (GlassRendering, bool)>(
            (t) => (t.glassRendering, t.isAmoled));
    final resolved =
        ChromeGlassSpec.resolve(amoled: amoled, rendering: chosen);
    return SettingsBlock(
      title: 'Glass rendering',
      detail: chosen == GlassRendering.auto
          ? 'Auto · ${resolved.frosted ? 'frosted' : 'refraction'} right now'
          : chosen.description,
      child: SettingsSegmented<GlassRendering>(
        semanticPrefix: 'Glass rendering',
        selected: chosen,
        options: [for (final r in GlassRendering.values) (r, r.label)],
        onChanged: context.read<ThemeProvider>().setGlassRendering,
      ),
    );
  }
}

class FontItem extends StatelessWidget {
  const FontItem({super.key});

  @override
  Widget build(BuildContext context) {
    final family =
        context.select<ThemeProvider, String>((t) => t.fontFamily);
    return SettingsNavRow(
      title: 'Font',
      value: family,
      onTap: () => FontPickerSheet.show(context),
    );
  }
}

class TextWeightItem extends StatelessWidget {
  const TextWeightItem({super.key});

  @override
  Widget build(BuildContext context) {
    final delta =
        context.select<ThemeProvider, int>((t) => t.fontWeightDelta);
    return SettingsBlock(
      title: 'Text weight',
      child: SettingsSegmented<int>(
        semanticPrefix: 'Text weight',
        selected: delta,
        options: [
          for (final d in const [-1, 0, 1]) (d, FontPickerSheet.weightLabel(d)),
        ],
        onChanged: context.read<ThemeProvider>().setFontWeightDelta,
      ),
    );
  }
}
