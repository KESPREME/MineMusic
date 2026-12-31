// Song transitions: how one song joins the next, with a picture that follows
// the settings.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../services/transition/fade_curves.dart';
import '../../../services/transition/transition_engine.dart';
import '../../../services/transition/transition_settings.dart';
import '../../../widgets/transition_trace_card.dart' show describeMix;
import '../../components/m3_slider.dart';
import '../../components/m3_snack.dart';
import '../../sheets/m3_sheet_parts.dart' show M3SheetPlace;
import '../../components/m3_track_row.dart' show M3RowPosition;
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../settings/m3_setting_rows.dart';

class M3TransitionsPage extends StatelessWidget {
  const M3TransitionsPage({super.key, this.settings, this.trace});

  final TransitionSettings? settings;
  final ValueListenable<MixTrace?>? trace;

  @override
  Widget build(BuildContext context) {
    final s = settings ?? context.read<MusicProvider>().transitionSettings;
    var lastMix = trace;
    if (lastMix == null) {
      try {
        lastMix = context.read<MusicProvider>().lastMixTrace;
      } on ProviderNotFoundException {
        lastMix = null;
      }
    }
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => _page(context, s, lastMix),
    );
  }

  Widget _page(BuildContext context, TransitionSettings s,
      ValueListenable<MixTrace?>? lastMix) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final automix = s.style == TransitionStyle.automix;
    final on = s.enabled;
    final quiet =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);

    Widget style(TransitionStyle value, String title, String blurb) =>
        M3SettingRow(
          title: title,
          subtitle: blurb,
          selected: s.style == value,
          color: s.style == value ? scheme.secondaryContainer : null,
          ink: s.style == value ? scheme.onSecondaryContainer : null,
          trailing:
              s.style == value ? const Icon(Icons.check_rounded) : null,
          onTap: on ? () => s.setStyle(value) : null,
        );
    ValueChanged<bool>? when(bool allowed, ValueChanged<bool> set) =>
        allowed ? set : null;

    return M3Page(
      title: 'Song transitions',
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Semantics(
                  label: !on
                      ? 'Songs play one after another'
                      : automix
                          ? 'AutoMix joins two songs on the beat'
                          : 'Two songs overlap for ${s.crossfadeSeconds} seconds',
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius:
                          BorderRadius.circular(M3Corners.extraLarge),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: CustomPaint(
                        size: const Size(double.infinity, 112),
                        painter: _Picture(
                          enabled: on,
                          automix: automix,
                          seconds: s.crossfadeSeconds,
                          scheme: scheme,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              M3SettingsGroup(children: [
                M3SettingSwitch(
                  title: 'Blend songs',
                  subtitle: on
                      ? 'Songs blend into each other'
                      : 'Songs play one after another',
                  value: on,
                  onChanged: s.setEnabled,
                ),
              ]),
              const M3SectionHeading('Style'),
              M3SettingsGroup(children: [
                style(TransitionStyle.crossfade, 'Crossfade',
                    'One fades out as the next fades in.'),
                style(TransitionStyle.automix, 'AutoMix',
                    'Listens to both songs and joins them on the beat when it can.'),
                if (automix)
                  M3SettingBlock(
                    title: 'Length',
                    child: Text(
                        'Every mix finds its own length, from the end of one '
                        'song and the start of the next.',
                        style: quiet),
                  )
                else
                  M3SettingBlock(
                    title: 'Crossfade length: ${s.crossfadeSeconds} s',
                    detail: 'How long the two songs overlap',
                    child: M3Slider(
                      value: s.crossfadeSeconds.toDouble(),
                      min: TransitionSettings.minSeconds.toDouble(),
                      max: TransitionSettings.maxSeconds.toDouble(),
                      step: 1,
                      semanticLabel: 'Crossfade length',
                      format: (v) => '${v.round()} s',
                      onChanged: on
                          ? (v) {
                              if (v.round() != s.crossfadeSeconds) {
                                s.setCrossfadeSeconds(v.round());
                              }
                            }
                          : null,
                    ),
                  ),
              ]),
              const M3SectionHeading('While they overlap'),
              M3SettingsGroup(children: [
                M3SettingSwitch(
                  title: 'Balance loudness',
                  subtitle:
                      'Holds the louder song down while they overlap, so neither buries the other.',
                  value: s.levelMatching,
                  onChanged: when(on, s.setLevelMatching),
                ),
                if (automix)
                  M3SettingSwitch(
                    title: 'Match tempo',
                    subtitle:
                        'Both songs meet on one gliding tempo, up to about 16 % apart. Needs a clear beat in each.',
                    value: s.matchTempo,
                    onChanged: when(on, s.setMatchTempo),
                  ),
                M3SettingSwitch(
                  title: 'Analyse on mobile data',
                  subtitle:
                      'Balancing and AutoMix read each upcoming song once (a few MB). Off keeps that to Wi-Fi.',
                  value: s.analyzeOnCellular,
                  onChanged: when(on, s.setAnalyzeOnCellular),
                ),
              ]),
              M3SettingsGroup(children: [
                M3SettingSwitch(
                  title: 'Transition between album songs',
                  subtitle: 'Off keeps albums gapless, the way they were made.',
                  value: s.crossfadeAlbums,
                  onChanged: when(on, s.setCrossfadeAlbums),
                ),
              ]),
              const M3SectionHeading('These work either way'),
              M3SettingsGroup(children: [
                M3SettingSwitch(
                  title: 'Fade out for the sleep timer',
                  subtitle: 'Let the music fade away instead of cutting off.',
                  value: s.sleepFade,
                  onChanged: s.setSleepFade,
                ),
                M3SettingSwitch(
                  title: 'Skip silence',
                  subtitle: 'Jump over silent passages inside a song.',
                  value: s.skipSilence,
                  onChanged: s.setSkipSilence,
                ),
              ]),
              if (lastMix != null) _LastMix(lastMix),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  'Transitions happen when a song runs out. Tapping next or '
                  'previous, seeking, or starting a new song never blends.',
                  style: quiet,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The engine's account of the latest mix. A tap copies the raw line.
class _LastMix extends StatelessWidget {
  const _LastMix(this.trace);

  final ValueListenable<MixTrace?> trace;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MixTrace?>(
        valueListenable: trace,
        builder: (context, mix, _) {
          if (mix == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: M3SheetPlace(
              position: M3RowPosition.single,
              child: M3SettingRow(
                title: 'Last transition',
                subtitle: [
                  for (final line in describeMix(mix))
                    '${line.label}: ${line.text}',
                ].join('\n'),
                trailing: const Icon(Icons.copy_rounded),
                onTap: () {
                  unawaited(Clipboard.setData(
                      ClipboardData(text: mix.toString())));
                  showM3Snack(context, message: 'Copied');
                },
              ),
            ),
          );
        },
      );
}

/// Two short waveforms: the song leaving on top, the one arriving below.
class _Picture extends CustomPainter {
  _Picture({
    required this.enabled,
    required this.automix,
    required this.seconds,
    required this.scheme,
  });

  final bool enabled;
  final bool automix;
  final int seconds;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final lane = (size.height - 8) / 2;
    const span = TransitionSettings.maxSeconds - TransitionSettings.minSeconds;
    final half = !enabled
        ? -0.07
        : automix
            ? 0.25
            : 0.08 + 0.22 * (seconds - TransitionSettings.minSeconds) / span;
    final from = w * (0.5 - half.abs());
    final to = w * (0.5 + half.abs());
    double smooth(double p) => p * p * (3 - 2 * p);
    if (enabled) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(from, 0, to, size.height),
            const Radius.circular(M3Corners.small)),
        Paint()..color = scheme.primaryContainer,
      );
    }
    final bar = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    void draw(double x, double mid, double share, int i, Color color) {
      final wave =
          0.5 + 0.28 * math.sin(i * 0.9) + 0.22 * math.sin(i * 0.37 + 1.7);
      final h = math.max(1.0, lane * (0.3 + 0.7 * wave) * share - 3);
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2),
          bar..color = color);
    }

    for (var i = 0, x = 3.0; x < w - 2; i++, x += 6) {
      final p = ((x - from) / (to - from)).clamp(0.0, 1.0);
      final a = x < from
          ? 1.0
          : (x >= to || !enabled
              ? 0.0
              : (automix ? 1 - smooth(p) : fallGain(p)));
      final b = x > to
          ? 1.0
          : (x <= from || !enabled
              ? 0.0
              : (automix ? smooth(p) : riseGain(p)));
      if (a > 0.04) draw(x, lane / 2, a, i, scheme.onSurfaceVariant);
      if (b > 0.04) draw(x, size.height - lane / 2, b, i + 7, scheme.primary);
    }
    // AutoMix joins on the beat: the grid both songs are locked to.
    if (enabled && automix) {
      final tick = Paint()
        ..strokeWidth = 2
        ..color = scheme.tertiary;
      for (var i = 0; i <= 4; i++) {
        final x = from + (to - from) * i / 4;
        canvas.drawLine(Offset(x, size.height / 2 - 5),
            Offset(x, size.height / 2 + 5), tick);
      }
    }
  }

  @override
  bool shouldRepaint(_Picture old) =>
      old.enabled != enabled ||
      old.automix != automix ||
      old.seconds != seconds ||
      old.scheme != scheme;
}
