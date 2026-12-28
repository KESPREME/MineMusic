// lib/widgets/settings/transition_controls.dart
//
// The two things the Song Transitions page asks for: which style, shown as
// what it does to two songs, and for a crossfade how long it lasts.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import '../../services/transition/transition_settings.dart';
import '../../theme/app_font.dart';
import '../home_sections.dart' show PressableScale;
import '../thin_slider.dart';
import 'settings_style.dart';
import 'transition_shapes.dart';

/// Crossfade | AutoMix as two cards that draw themselves.
class TransitionStyleChooser extends StatelessWidget {
  const TransitionStyleChooser({super.key, required this.settings});

  final TransitionSettings settings;

  @override
  Widget build(BuildContext context) {
    Widget card(TransitionStyle style, String title, String blurb) =>
        _StyleCard(
          selected: settings.style == style,
          style: style,
          seconds: settings.crossfadeSeconds,
          title: title,
          blurb: blurb,
          onTap: () => settings.setStyle(style),
        );
    final crossfade = card(TransitionStyle.crossfade, 'Crossfade',
        'One fades out as the next fades in.');
    final automix = card(TransitionStyle.automix, 'AutoMix',
        'Listens to both songs and joins them on the beat when it can.');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          // Side by side only while a half still holds its title on one line.
          final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
          if ((box.maxWidth - 12) / 2 < 110 * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [crossfade, const SizedBox(height: 12), automix],
            );
          }
          // Stretch needs a bounded height, which a scrolling column does not
          // have, so the row measures its tallest card first.
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: crossfade),
                const SizedBox(width: 12),
                Expanded(child: automix),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({
    required this.selected,
    required this.style,
    required this.seconds,
    required this.title,
    required this.blurb,
    required this.onTap,
  });

  final bool selected;
  final TransitionStyle style;
  final int seconds;
  final String title;
  final String blurb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    void choose() {
      if (!selected) HapticFeedback.selectionClick();
      onTap();
    }

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '$title. $blurb',
      onTap: choose,
      excludeSemantics: true,
      child: PressableScale(
        onTap: choose,
        child: AnimatedContainer(
          duration: Motion.normal,
          curve: Motion.standard,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.12)
                : SettingsStyle.fill,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0),
              width: 1.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 48,
                child: TransitionShapes(
                  enabled: true,
                  style: style,
                  seconds: seconds,
                  height: 48,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text(title, style: SettingsStyle.title())),
                  AnimatedScale(
                    scale: selected ? 1 : 0.6,
                    duration: Motion.normal,
                    curve: Motion.standard,
                    child: AnimatedOpacity(
                      opacity: selected ? 1 : 0,
                      duration: Motion.fast,
                      child: Icon(Icons.check_circle_rounded,
                          size: 18, color: accent),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(blurb, style: SettingsStyle.detail()),
            ],
          ),
        ),
      ),
    );
  }
}

/// The 1-12 second slider with a live value.
class CrossfadeLength extends StatefulWidget {
  const CrossfadeLength({super.key, required this.settings});

  final TransitionSettings settings;

  @override
  State<CrossfadeLength> createState() => _CrossfadeLengthState();
}

class _CrossfadeLengthState extends State<CrossfadeLength> {
  double? _drag;

  int _secondsOf(double v) =>
      (TransitionSettings.minSeconds +
              v * (TransitionSettings.maxSeconds - TransitionSettings.minSeconds))
          .round();

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final accent = Theme.of(context).colorScheme.primary;
    const span = TransitionSettings.maxSeconds - TransitionSettings.minSeconds;
    final shown = _drag == null ? s.crossfadeSeconds : _secondsOf(_drag!);
    final value = (s.crossfadeSeconds - TransitionSettings.minSeconds) / span;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Crossfade length', style: SettingsStyle.title()),
                    const SizedBox(height: 2),
                    Text('How long the two songs overlap',
                        style: SettingsStyle.detail()),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '$shown s',
                style: AppFont.style(
                  color: accent,
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ThinSlider(
            value: _drag ?? value,
            semanticLabel: 'Crossfade length, $shown seconds',
            idleHeight: 8,
            activeHeight: 12,
            activeColor: accent,
            inactiveColor: Colors.white.withValues(alpha: 0.18),
            onValueChangeStart: () => setState(() => _drag = value),
            onValueChange: (v) {
              final before = _secondsOf(_drag ?? value);
              final after = _secondsOf(v);
              setState(() => _drag = v);
              if (after != before) {
                HapticFeedback.selectionClick();
                s.setCrossfadeSeconds(after);
              }
            },
            onValueChangeFinished: () => setState(() => _drag = null),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final t in const ['1 s', '12 s'])
                Text(t, style: SettingsStyle.caption()),
            ],
          ),
        ],
      ),
    );
  }
}
