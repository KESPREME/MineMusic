// lib/widgets/settings/items/appearance_items.dart
//
// The settings on the Appearance page.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../design/glass/chrome_glass.dart';
import '../../../m3/theme/m3_theme.dart';
import '../../../m3/tokens/m3_type.dart';
import '../../../providers/accent_controller.dart';
import '../../../providers/mini_player_visibility.dart';
import '../../../providers/theme_provider.dart';
import '../../../services/moments/moments_controller.dart';
import '../../../theme/app_font.dart';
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

class M3ModeItem extends StatelessWidget {
  const M3ModeItem({super.key});

  @override
  Widget build(BuildContext context) {
    final chosen =
        context.select<ThemeProvider, M3Appearance>((t) => t.m3Appearance);
    // Only what changes the screen is offered (see [kM3LightReady]).
    const options = kM3LightReady
        ? [
            (M3Appearance.system, 'System'),
            (M3Appearance.light, 'Light'),
            (M3Appearance.dark, 'Dark'),
            (M3Appearance.black, 'Black'),
          ]
        : [(M3Appearance.dark, 'Dark'), (M3Appearance.black, 'Black')];
    return SettingsBlock(
      title: 'Theme mode',
      child: SettingsSegmented<M3Appearance>(
        semanticPrefix: 'Theme mode',
        selected: kM3LightReady || chosen == M3Appearance.black
            ? chosen
            : M3Appearance.dark,
        options: options,
        onChanged: context.read<ThemeProvider>().setM3Appearance,
      ),
    );
  }
}

/// What the choices are called, in both themes.
const List<(MiniPlayerMode, String)> kMiniPlayerChoices = [
  (MiniPlayerMode.always, 'Always'),
  (MiniPlayerMode.whilePlaying, 'While playing'),
  (MiniPlayerMode.hidden, 'Hidden'),
];

class MiniPlayerItem extends StatelessWidget {
  const MiniPlayerItem({super.key});

  @override
  Widget build(BuildContext context) => SettingsBlock(
        title: 'Mini player',
        detail: 'The bar with the playing song. Swipe it down to put it away',
        child: ListenableBuilder(
          listenable: MiniPlayerVisibility.instance,
          builder: (context, _) => SettingsSegmented<MiniPlayerMode>(
            semanticPrefix: 'Mini player',
            options: kMiniPlayerChoices,
            selected: MiniPlayerVisibility.instance.mode,
            onChanged: MiniPlayerVisibility.instance.setMode,
          ),
        ),
      );
}

/// Home's card for festivals and the year in review.
class SeasonalMomentsItem extends StatelessWidget {
  const SeasonalMomentsItem({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: MomentsController.instance,
        builder: (context, _) => SettingsSwitchRow(
          title: 'Seasonal moments',
          subtitle: 'A small card on Home for festivals and your year',
          value: MomentsController.instance.enabled,
          onChanged: MomentsController.instance.setEnabled,
        ),
      );
}

class M3ColorSourceItem extends StatelessWidget {
  const M3ColorSourceItem({super.key});

  @override
  Widget build(BuildContext context) {
    final (chosen, hasWallpaper) = context
        .select<ThemeProvider, (M3ColorSource, bool)>(
            (t) => (t.m3ColorSource, t.systemPalette != null));
    return SettingsBlock(
      title: 'Colour from',
      detail: switch (chosen) {
        M3ColorSource.wallpaper => hasWallpaper
            ? 'Your wallpaper'
            : 'No wallpaper colours on this phone, a default is used',
        M3ColorSource.albumArt => "The playing song's cover",
        M3ColorSource.accent => 'The accent colour',
      },
      child: SettingsSegmented<M3ColorSource>(
        semanticPrefix: 'Colour from',
        selected: chosen,
        options: const [
          (M3ColorSource.wallpaper, 'Wallpaper'),
          (M3ColorSource.albumArt, 'Album art'),
          (M3ColorSource.accent, 'Accent'),
        ],
        onChanged: context.read<ThemeProvider>().setM3ColorSource,
      ),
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
    final (chosen, materialYou) = context.select<ThemeProvider, (String, bool)>(
        (t) => (t.fontFamily, t.isMaterialYou));
    // The default choice is this theme's own face in Material You.
    final family = materialYou && chosen == AppFont.defaultFamily
        ? kM3FontFamily
        : chosen;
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
