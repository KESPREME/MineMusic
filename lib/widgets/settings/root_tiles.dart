// lib/widgets/settings/root_tiles.dart
//
// Equalizer and Transitions on the first page, each drawn as what is set: the
// real response curve, and two songs overlapping the way they will.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../../screens/equalizer_screen.dart';
import '../../screens/song_transitions_screen.dart';
import '../../services/equalizer_service.dart';
import '../../theme/app_font.dart';
import '../eq/eq_curve_glyph.dart';
import '../home_sections.dart' show PressableScale;
import 'glass_card.dart';
import 'settings_style.dart';
import 'transition_shapes.dart';

const double _pictureHeight = 76;

/// Side by side, or one above the other when large text would not fit.
class SettingsTilePair extends StatelessWidget {
  const SettingsTilePair({super.key, required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final grow = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          if ((box.maxWidth - 12) / 2 < 108 * grow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [first, const SizedBox(height: 12), second],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 12),
              Expanded(child: second),
            ],
          );
        },
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    required this.state,
    required this.picture,
    required this.onTap,
  });

  final String title;
  final String state;
  final Widget picture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    void open() {
      HapticFeedback.lightImpact();
      onTap();
    }

    return Semantics(
      container: true,
      button: true,
      label: '$title, $state',
      onTap: open,
      excludeSemantics: true,
      child: PressHighlight(
        radius: 24,
        child: PressableScale(
          onTap: open,
          child: GlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                      height: _pictureHeight,
                      width: double.infinity,
                      child: picture),
                  const SizedBox(height: 16),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: SettingsStyle.title()
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    state,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppFont.style(
                      color: SettingsStyle.secondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the equalizer is doing, in words.
String equalizerState(EqualizerService eq) => eq.isEnabled
    ? eq.currentPresetName
    : (eq.isPlatformAvailable ? 'Off' : 'Not on this phone');

class EqualizerTile extends StatelessWidget {
  const EqualizerTile({super.key});

  @override
  Widget build(BuildContext context) {
    final eq = EqualizerService();
    final accent = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: eq,
      builder: (context, _) => _Tile(
        title: 'Equalizer',
        state: equalizerState(eq),
        onTap: () => EqualizerScreen.open(context),
        picture: RepaintBoundary(
          child: EqCurveGlyph(
            bands: eq.bands,
            gains: eq.profile.gains,
            color: accent,
            active: eq.isEnabled,
            height: _pictureHeight,
          ),
        ),
      ),
    );
  }
}

class TransitionsTile extends StatelessWidget {
  const TransitionsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.read<MusicProvider>().transitionSettings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _Tile(
        title: 'Transitions',
        state: SongTransitionsScreen.summary(settings),
        onTap: () => openSongTransitions(context),
        picture: TransitionShapes(
          enabled: settings.enabled,
          style: settings.style,
          seconds: settings.crossfadeSeconds,
          height: _pictureHeight,
        ),
      ),
    );
  }
}

void openSongTransitions(BuildContext context) {
  Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const SongTransitionsScreen()),
  );
}
