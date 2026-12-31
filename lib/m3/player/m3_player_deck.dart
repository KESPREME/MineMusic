import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:provider/provider.dart';

import '../../core/gestures/fine_scrub.dart';
import '../../models/lyrics_entry.dart';
import '../../providers/music_provider.dart';
import '../../services/audio_output_service.dart';
import '../../services/lyrics/lyric_clock.dart';
import '../../services/lyrics/lyric_sweep.dart' show activeLineIndex;
import '../../services/transition/transition_engine.dart';
import '../../widgets/transition_glyph.dart';
import '../components/m3_button_group.dart';
import '../components/m3_buttons.dart';
import '../components/m3_connected_group.dart';
import '../components/m3_play_pause.dart';
import '../components/m3_press.dart';
import '../components/m3_spring_value.dart';
import '../components/m3_tone.dart';
import '../components/m3_volume_slider.dart';
import '../components/m3_wavy_seek_bar.dart';
import '../sheets/m3_song_sheets.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';
import 'm3_player_layout.dart';
import 'm3_player_screen.dart';
import 'm3_player_swap.dart';

/// The wavy bar with the time behind and ahead under it, the mark where AutoMix
/// will leave the song, and "Mixing" while it does. A slowed scrub is named
/// there too.
class M3PlayerSeek extends StatefulWidget {
  const M3PlayerSeek({
    super.key,
    required this.provider,
    required this.position,
    required this.trackId,
    required this.duration,
    required this.playing,
    required this.handover,
    required this.timeLine,
    required this.onSeek,
  });

  final MusicProvider provider;
  final ValueNotifier<Duration> position;
  final String trackId;
  final Duration duration;
  final bool playing;

  /// See [M3WavySeekBar.handover].
  final Object? handover;
  final double timeLine;
  final ValueChanged<Duration> onSeek;

  @override
  State<M3PlayerSeek> createState() => _M3PlayerSeekState();
}

class _M3PlayerSeekState extends State<M3PlayerSeek> {
  final ValueNotifier<SeekSpeed> _speed = ValueNotifier(SeekSpeed.full);
  final ValueNotifier<Duration?> _scrub = ValueNotifier(null);

  @override
  void dispose() {
    _scrub.dispose();
    _speed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: M3PlayerLayout.timesTop,
          height: widget.timeLine,
          child: _Times(
            provider: provider,
            position: widget.position,
            scrub: _scrub,
            duration: widget.duration,
            speed: _speed,
          ),
        ),
        // Last, so a finger on the times' row still finds the bar.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: M3PlayerLayout.seekBar,
          child: ValueListenableBuilder(
            valueListenable: provider.upcomingMix,
            builder: (context, mix, _) => _WhileMixing(
              state: provider.transitionState,
              // A plain crossfade too: it is as close to the ends.
              when: (s) => s.isFading,
              builder: (context, mixing) => M3WavySeekBar(
                position: widget.position,
                duration: widget.duration,
                playing: widget.playing,
                mixing: mixing,
                handover: widget.handover,
                // The length check keeps a plan for another cut off this bar.
                markAt: mix != null &&
                        !mix.isNone &&
                        mix.isMix &&
                        mix.currentId == widget.trackId &&
                        (mix.durationMs - widget.duration.inMilliseconds)
                                .abs() <=
                            1500
                    ? Duration(milliseconds: mix.startAtMs)
                    : null,
                onSeekEnd: widget.onSeek,
                onSpeedChanged: (speed) => _speed.value = speed,
                onScrub: (at) => _scrub.value = at,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Elapsed at the start, remaining at the end: of the song, or of where a drag
/// would take it. Rebuilds once a second.
class _Times extends StatefulWidget {
  const _Times({
    required this.provider,
    required this.position,
    required this.scrub,
    required this.duration,
    required this.speed,
  });

  final MusicProvider provider;
  final ValueNotifier<Duration> position;
  final ValueNotifier<Duration?> scrub;
  final Duration duration;
  final ValueListenable<SeekSpeed> speed;

  @override
  State<_Times> createState() => _TimesState();
}

class _TimesState extends State<_Times> {
  int get _now => (widget.scrub.value ?? widget.position.value).inSeconds;
  late int _second = _now;

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_onPosition);
    widget.scrub.addListener(_onPosition);
  }

  @override
  void didUpdateWidget(_Times old) {
    super.didUpdateWidget(old);
    _second = _now;
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    widget.scrub.removeListener(_onPosition);
    super.dispose();
  }

  void _onPosition() {
    final second = _now;
    if (second != _second) setState(() => _second = second);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = M3Type.tabular(M3Type.of(context).baseline.labelMedium!)
        .copyWith(color: scheme.onSurfaceVariant);
    final at = Duration(seconds: _second);
    final left = widget.duration - at;
    // The bar runs from left to right in every language.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(m3Clock(at), maxLines: 1, style: style),
              // No length yet, no time left to tell; its place is kept.
              Visibility(
                visible: widget.duration > Duration.zero,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Text(
                  '-${m3Clock(left.isNegative ? Duration.zero : left)}',
                  maxLines: 1,
                  style: style,
                ),
              ),
            ],
          ),
          // One place between the times: the drag's speed while it is
          // slowed, else "Mixing".
          ValueListenableBuilder<SeekSpeed>(
            valueListenable: widget.speed,
            child: _Mixing(state: widget.provider.transitionState),
            builder: (context, speed, mixing) => M3Swap(
              identity: speed,
              from: const Offset(0, 4),
              child: speed.label == null
                  ? mixing!
                  : Text(speed.label!,
                      maxLines: 1,
                      style: style.copyWith(color: scheme.primary)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rebuilds [builder] only when [when] turns, by default a mix that starts or
/// stops being heard: the engine reports every few milliseconds.
class _WhileMixing extends StatefulWidget {
  const _WhileMixing(
      {required this.state, this.when = _isMixing, required this.builder});

  static bool _isMixing(TransitionUiState state) => state.isMixing;

  final ValueListenable<TransitionUiState> state;
  final bool Function(TransitionUiState state) when;
  final Widget Function(BuildContext context, bool mixing) builder;

  @override
  State<_WhileMixing> createState() => _WhileMixingState();
}

class _WhileMixingState extends State<_WhileMixing> {
  late bool _on = widget.when(widget.state.value);

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onState);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    final on = widget.when(widget.state.value);
    if (on != _on) setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _on);
}

/// Names a real mix while the leaving song can still be heard.
class _Mixing extends StatelessWidget {
  const _Mixing({required this.state});

  final ValueListenable<TransitionUiState> state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = M3Type.of(context)
        .emphasized
        .labelMedium!
        .copyWith(color: scheme.primary);
    return IgnorePointer(
      child: _WhileMixing(
        state: state,
        builder: (context, on) => M3Swap(
          identity: on,
          from: const Offset(0, 4),
          child: on
              ? Semantics(
                  liveRegion: true,
                  label: 'Mixing',
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomPaint(
                        size: const Size(14, 12),
                        painter: TransitionGlyphPainter(scheme.primary),
                      ),
                      const SizedBox(width: 4),
                      Text('Mixing', maxLines: 1, style: style),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Previous, a big play button, next. Media controls follow the timeline, so
/// they keep their order right to left.
class M3PlayerTransport extends StatelessWidget {
  const M3PlayerTransport({
    super.key,
    required this.height,
    required this.playing,
    required this.loading,
    required this.compact,
    required this.travel,
    required this.other,
    required this.onPrevious,
    required this.onPlayPause,
    required this.onNext,
  });

  final double height;

  /// Sounding, or on its way: a tap pauses it.
  final bool playing;
  final bool loading;

  /// The small form under the words and the queue.
  final bool compact;

  /// 0 where the big form is, 1 where the small one is. On the way each keeps
  /// its side buttons where the other has them.
  final ValueListenable<double> travel;

  /// The height of the other form.
  final double other;

  /// From the middle to the middle of a side button.
  static double _reach(double height, bool compact) => compact
      ? height / 2 + 24 + 56 / 2
      : height / 2 + 16 + height * 5 / 12;

  final VoidCallback onPrevious;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final shift =
        _reach(other, !compact) * height / other - _reach(height, compact);
    M3GroupButton side(
            double sign, IconData icon, String label, VoidCallback onPressed) =>
        M3GroupButton(
          icon: icon,
          semanticLabel: label,
          onPressed: onPressed,
          tone: M3Tone.secondaryContainer,
          width: compact ? M3ButtonSize.medium.height : height * 5 / 6,
          shift: _Along(
              travel, (t) => sign * shift * (compact ? 1 - t : t)),
        );

    // One group, so that the pressed one takes its room from the others.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: M3SpringValue(
        target: playing ? 1 : 0,
        spring: (m) => m.spatialFast,
        builder: (context, play) => M3ButtonGroup(
          height: height,
          gap: compact ? 24 : 16,
          buttons: [
            side(-1, Icons.skip_previous_rounded, 'Previous', onPrevious),
            M3GroupButton.custom(
              tone: M3Tone.primary,
              width: height,
              square: play,
              squareRadius: height * 28 / 96,
              onPressed: onPlayPause,
              builder: (press, outline) => M3PlayPause(
                playing: playing,
                loading: loading,
                onPressed: onPlayPause,
                size: height,
                press: press,
                outline: outline,
              ),
            ),
            side(1, Icons.skip_next_rounded, 'Next', onNext),
          ],
        ),
      ),
    );
  }
}

/// [of] the travel, for a painter to listen to.
class _Along implements ValueListenable<double> {
  const _Along(this.travel, this.of);

  final ValueListenable<double> travel;
  final double Function(double travel) of;

  @override
  double get value => of(travel.value);

  @override
  void addListener(VoidCallback listener) => travel.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => travel.removeListener(listener);
}

/// Shuffle, repeat, sleep timer and output; lo-fi and the animated cover too
/// while they are on, to be turned off where they are seen or heard. Turning
/// them on is in the song's More sheet.
class M3PlayerToggles extends StatelessWidget {
  const M3PlayerToggles({
    super.key,
    required this.provider,
    required this.shuffle,
    required this.repeat,
    required this.sleep,
    required this.lofi,
    required this.canvas,
  });

  final MusicProvider provider;
  final bool shuffle;
  final RepeatMode repeat;

  /// Minutes, 0 for the end of the song, null when off.
  final int? sleep;
  final bool lofi;
  final bool canvas;

  static IconData _outputIcon(String? kind) => switch (kind) {
        'bluetooth' => Icons.bluetooth_audio_rounded,
        'wired' => Icons.headphones_rounded,
        'usb' => Icons.usb_rounded,
        'hdmi' => Icons.tv_rounded,
        _ => Icons.speaker_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final (kind, name) = context.select<AudioOutputService?, (String?, String)>(
        (a) => (a?.active?.kind, a?.activeName ?? 'This phone'));

    return LayoutBuilder(
      builder: (context, box) {
        // One step between buttons however many there are, so that they stand
        // in the middle and move by half a step when one comes or goes.
        final step = math.max((box.maxWidth - kMinInteractiveDimension) / 5,
            kMinInteractiveDimension);
        // Where the middle of the four is, in steps.
        final centre = ((lofi ? 1 : 0) - (canvas ? 1 : 0)) / 2;
        final forward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
        return M3SpringValue(
          target: centre,
          spring: (m) => m.spatialFast,
          builder: (context, at) {
            final shift =
                _Along(at, (at) => (at - centre) * step * forward);
            M3GroupButton toggle(IconData icon, String label, bool on,
                    VoidCallback onPressed) =>
                // A 40 dp circle in a 48 dp slot.
                M3GroupButton(
                  icon: icon,
                  semanticLabel: label,
                  selected: on,
                  tone: M3Tone.surface,
                  width: kMinInteractiveDimension,
                  inset: 4,
                  shift: shift,
                  onPressed: onPressed,
                );
            return Center(
              child: M3ButtonGroup(
                height: M3ButtonSize.small.height,
                iconSize: M3ButtonSize.small.iconButtonIcon,
                gap: step - kMinInteractiveDimension,
                buttons: [
                  if (lofi)
                    toggle(Icons.coffee_rounded, 'Lo-fi', true,
                        provider.lofi.toggle),
                  toggle(Icons.shuffle_rounded, 'Shuffle', shuffle,
                      provider.toggleShuffle),
                  toggle(
                    repeat == RepeatMode.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded,
                    switch (repeat) {
                      RepeatMode.off => 'Repeat off',
                      RepeatMode.all => 'Repeat all',
                      RepeatMode.one => 'Repeat one',
                    },
                    repeat != RepeatMode.off,
                    provider.cycleRepeatMode,
                  ),
                  toggle(
                    sleep == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
                    switch (sleep) {
                      null => 'Sleep timer',
                      0 => 'Sleep timer, end of song',
                      final minutes => 'Sleep timer, $minutes minutes',
                    },
                    sleep != null,
                    () => showM3SleepTimerSheet(context),
                  ),
                  // Lit while the sound goes somewhere else than the phone.
                  toggle(
                    _outputIcon(kind),
                    'Output, $name',
                    const {'bluetooth', 'wired', 'usb', 'hdmi'}.contains(kind),
                    () => showM3OutputSheet(context),
                  ),
                  if (canvas)
                    toggle(
                      Icons.motion_photos_on_rounded,
                      'Animated cover art',
                      true,
                      () => provider.setAnimatedCanvasEnabled(false),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// The phone's media volume. A drag writes it without telling everyone else.
class M3PlayerVolume extends StatefulWidget {
  const M3PlayerVolume({super.key});

  @override
  State<M3PlayerVolume> createState() => _M3PlayerVolumeState();
}

class _M3PlayerVolumeState extends State<M3PlayerVolume> {
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final audio = context.watch<AudioOutputService?>();
    if (audio == null) return const SizedBox.shrink();
    return M3VolumeSlider(
      quiet: true,
      value: (_dragged ?? audio.volume).clamp(0.0, 1.0),
      onChanged: (v) {
        setState(() => _dragged = v);
        audio.setDeviceVolume(v, notify: false);
      },
      onChangeEnd: (v) {
        setState(() => _dragged = null);
        audio.setDeviceVolume(v);
      },
    );
  }
}

/// The line being sung, over the seek bar. A tap opens all the words.
class M3PlayerStrip extends StatefulWidget {
  const M3PlayerStrip({
    super.key,
    required this.clock,
    required this.lyrics,
    required this.compact,
    required this.onTap,
  });

  /// The smaller line, for a small screen with large text.
  final bool compact;

  final LyricClock clock;

  /// Timed, and for the song on screen. Null leaves the row empty: it is kept,
  /// or the cover would change size when the words of a song arrive.
  final List<LyricsEntry>? lyrics;
  final VoidCallback onTap;

  @override
  State<M3PlayerStrip> createState() => _M3PlayerStripState();
}

class _M3PlayerStripState extends State<M3PlayerStrip> {
  int _index = -1;
  bool _listening = false;

  int _now() {
    final lyrics = widget.lyrics;
    return lyrics == null
        ? -1
        : activeLineIndex(lyrics, widget.clock.positionMs);
  }

  void _resolve() {
    final index = _now();
    if (index != _index && mounted) setState(() => _index = index);
  }

  // The clock only runs for who listens, so a hidden strip does not.
  void _listen(bool on) {
    if (on == _listening) return;
    _listening = on;
    if (on) {
      widget.clock.addListener(_resolve);
    } else {
      widget.clock.removeListener(_resolve);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen(TickerMode.valuesOf(context).enabled);
    // Also while hidden: it may be on its way out, and still be read.
    _index = _now();
  }

  @override
  void didUpdateWidget(M3PlayerStrip old) {
    super.didUpdateWidget(old);
    if (!identical(old.lyrics, widget.lyrics)) {
      _index = _now();
    }
  }

  @override
  void dispose() {
    _listen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lyrics = widget.lyrics;
    final line = lyrics != null && _index >= 0 && _index < lyrics.length
        ? lyrics[_index]
        : null;
    final words = line == null || line.isMusicalBreak ? '' : line.text.trim();
    final text = words.isNotEmpty || lyrics == null
        ? words
        : (_index < 0 ? 'Lyrics start soon' : 'Instrumental');
    return ExcludeSemantics(
      excluding: lyrics == null,
      child: _row(context, scheme, words, text),
    );
  }

  Widget _row(
      BuildContext context, ColorScheme scheme, String words, String text) {
    final type = M3Type.of(context).emphasized;
    final style = (widget.compact ? type.bodyMedium! : type.bodyLarge!)
        .copyWith(
            color:
                words.isEmpty ? scheme.onSurfaceVariant : scheme.primary);
    return M3Press(
      onTap: widget.lyrics == null ? null : widget.onTap,
      semanticLabel: '$text, open lyrics',
      stateLayerColor: scheme.onSurface,
      stateLayerShape: (_) => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(M3Corners.medium)),
      builder: (context, _, __) => SizedBox.expand(
        child: ClipRect(
          child: M3Swap(
            identity: (_index, text),
            from: const Offset(0, 12),
            inTurn: true,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Song, lyrics, up next.
class M3PlayerViews extends StatelessWidget {
  const M3PlayerViews({
    super.key,
    required this.view,
    required this.onChanged,
  });

  final M3PlayerView view;
  final ValueChanged<M3PlayerView> onChanged;

  @override
  Widget build(BuildContext context) => M3ConnectedGroup<M3PlayerView>(
        segments: const [
          M3Segment(
              value: M3PlayerView.song,
              icon: Icons.music_note_rounded,
              label: 'Song'),
          M3Segment(
              value: M3PlayerView.lyrics,
              icon: Icons.lyrics_rounded,
              label: 'Lyrics'),
          M3Segment(
              value: M3PlayerView.queue,
              icon: Icons.queue_music_rounded,
              label: 'Up next'),
        ],
        selected: {view},
        squeeze: true,
        onChanged: (chosen) => onChanged(chosen.first),
      );
}
