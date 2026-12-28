import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../design/tokens/motion.dart';
import '../providers/music_provider.dart';
import '../services/transition/transition_engine.dart';
import '../services/transition/transition_settings.dart';
import '../widgets/settings/settings_rows.dart';
import '../widgets/settings/settings_scaffold.dart';
import '../widgets/settings/settings_style.dart';
import '../widgets/settings/transition_controls.dart';
import '../widgets/transition_diagram.dart';
import '../widgets/transition_trace_card.dart';

/// Song Transitions: how one song joins the next.
///
/// Modelled on Apple Music (Settings > Music > Song Transitions: a switch, a
/// Transition Style of Crossfade or AutoMix, a 1-12 second slider) with the
/// options BitChord adds. The picture at the top is live: it redraws as the
/// slider moves, over the same gain curves the player uses.
class SongTransitionsScreen extends StatelessWidget {
  const SongTransitionsScreen({super.key, this.settings, this.trace});

  /// Overrides the app's settings (tests).
  final TransitionSettings? settings;

  /// Overrides the account of the last transition (tests).
  final ValueListenable<MixTrace?>? trace;

  /// A one-line summary for a settings row.
  static String summary(TransitionSettings s) {
    if (!s.enabled) return 'Off';
    return s.style == TransitionStyle.automix
        ? 'AutoMix'
        : 'Crossfade · ${s.crossfadeSeconds} s';
  }

  @override
  Widget build(BuildContext context) {
    final s = settings ?? context.read<MusicProvider>().transitionSettings;
    final lastMix = trace ?? _traceOf(context);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => _page(context, s, lastMix),
    );
  }

  Widget _page(BuildContext context, TransitionSettings s,
      ValueListenable<MixTrace?>? lastMix) {
    final automix = s.style == TransitionStyle.automix;

    return SettingsPageScaffold(
      title: 'Song transitions',
      children: [
        // The live picture.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: TransitionDiagram(
            seconds: s.crossfadeSeconds,
            style: s.style,
            enabled: s.enabled,
          ),
        ),

        SettingsGroup(
          children: [
            SettingsSwitchRow(
              title: 'Blend songs',
              subtitle: s.enabled
                  ? 'Songs blend into each other'
                  : 'Songs play one after another',
              value: s.enabled,
              onChanged: s.setEnabled,
            ),
          ],
        ),

        // Visible but asleep while transitions are off, so the page shows
        // what turning them on gives.
        _Dimmed(
          dimmed: !s.enabled,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Caption('Style'),
              TransitionStyleChooser(settings: s),
              const SizedBox(height: 12),
              // One length per style: a crossfade has its seconds, AutoMix
              // works its own out.
              SettingsGroup(
                children: [
                  AnimatedSize(
                    duration: Motion.emphasized,
                    curve: Motion.standard,
                    alignment: Alignment.topCenter,
                    child: automix
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                            child: SizedBox(
                              width: double.infinity,
                              child: Text(
                                'Every mix finds its own length, from the end '
                                'of one song and the start of the next.',
                                style: SettingsStyle.detail(),
                              ),
                            ),
                          )
                        : CrossfadeLength(settings: s),
                  ),
                ],
              ),
              const _Caption('While they overlap'),
              SettingsGroup(
                children: [
                  SettingsSwitchRow(
                    title: 'Balance loudness',
                    subtitle:
                        'Holds the louder song down while they overlap, so neither buries the other.',
                    value: s.levelMatching,
                    onChanged: s.setLevelMatching,
                  ),
                  if (automix)
                    SettingsSwitchRow(
                      title: 'Match tempo',
                      subtitle:
                          'Both songs meet on one gliding tempo, up to about 16 % apart. Needs a clear beat in each.',
                      value: s.matchTempo,
                      onChanged: s.setMatchTempo,
                    ),
                  SettingsSwitchRow(
                    title: 'Analyse on mobile data',
                    subtitle:
                        'Balancing and AutoMix read each upcoming song once (a few MB). Off keeps that to Wi-Fi.',
                    value: s.analyzeOnCellular,
                    onChanged: s.setAnalyzeOnCellular,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SettingsGroup(
                children: [
                  SettingsSwitchRow(
                    title: 'Transition between album tracks',
                    subtitle: 'Off keeps albums gapless, the way they were made.',
                    value: s.crossfadeAlbums,
                    onChanged: s.setCrossfadeAlbums,
                  ),
                ],
              ),
            ],
          ),
        ),

        // These do not depend on transitions being on.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Caption('These work either way'),
            SettingsGroup(
              children: [
                SettingsSwitchRow(
                  title: 'Fade out for the sleep timer',
                  subtitle: 'Let the music fade away instead of cutting off.',
                  value: s.sleepFade,
                  onChanged: s.setSleepFade,
                ),
                SettingsSwitchRow(
                  title: 'Skip silence',
                  subtitle: 'Jump over silent passages inside a song.',
                  value: s.skipSilence,
                  onChanged: s.setSkipSilence,
                ),
              ],
            ),
          ],
        ),

        if (lastMix != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: TransitionTraceCard(trace: lastMix),
          ),

        Padding(
          padding: const EdgeInsets.fromLTRB(36, 18, 36, 0),
          child: Text(
            'Transitions happen when a song runs out. Tapping next or '
            'previous, seeking, or starting a new song never blends.',
            style: SettingsStyle.detail(),
          ),
        ),
      ],
    );
  }
}

/// The app's own record of the last transition, when there is a provider (a
/// screen opened bare, as the tests do, has none).
ValueListenable<MixTrace?>? _traceOf(BuildContext context) {
  try {
    return context.read<MusicProvider>().lastMixTrace;
  } catch (_) {
    return null;
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(36, 22, 20, 10),
        child: Semantics(
          header: true,
          child: Text(text, style: SettingsStyle.caption()),
        ),
      );
}

/// Fades and locks its child while [dimmed].
class _Dimmed extends StatelessWidget {
  const _Dimmed({required this.dimmed, required this.child});
  final bool dimmed;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        duration: Motion.normal,
        opacity: dimmed ? 0.38 : 1.0,
        child: IgnorePointer(ignoring: dimmed, child: child),
      );
}
