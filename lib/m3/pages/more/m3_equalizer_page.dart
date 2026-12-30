// The equalizer: thick vertical sliders with one smooth curve through them,
// presets as chips. Touching anything while it is off switches it on.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/eq/eq_models.dart';
import '../../../services/eq/eq_presets.dart';
import '../../../services/equalizer_service.dart';
import '../../../services/eq/eq_curves.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_slider.dart';
import '../../components/m3_snack.dart';
import '../../components/m3_switch.dart';
import '../../motion/m3_spring.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../settings/m3_setting_rows.dart';
import 'm3_route.dart';

class M3EqualizerPage extends StatefulWidget {
  const M3EqualizerPage({super.key, this.service});

  /// The engine to drive (the app's unless a test passes its own).
  final EqualizerService? service;

  @override
  State<M3EqualizerPage> createState() => _M3EqualizerPageState();
}

class _M3EqualizerPageState extends State<M3EqualizerPage> {
  late final EqualizerService _eq = widget.service ?? EqualizerService();
  Timer? _compare;

  @override
  void dispose() {
    _compare?.cancel();
    _eq.setBypass(false);
    super.dispose();
  }

  void _ensureOn() {
    if (_eq.isPlatformAvailable && !_eq.profile.enabled) {
      _eq.setEnabled(true);
    }
  }

  Future<void> _save() async {
    final name = await m3AskName(context, title: 'Save preset');
    if (name == null || !mounted) return;
    M3Haptics.commit();
    final saved = _eq.saveUserPreset(name);
    showM3Snack(context, message: 'Saved \u201c${saved.name}\u201d');
  }

  Future<void> _presetMenu(UserEqPreset preset) async {
    M3Haptics.commit();
    final action = await openM3Sheet<String>(
      context,
      label: preset.name,
      builder: (sheet, scroll) =>
          M3SheetScroll(controller: scroll, children: [
        M3SheetHeading(preset.name),
        M3SheetGroup(children: [
          M3SheetRow(
              icon: Icons.edit_rounded,
              label: 'Rename',
              onTap: () => Navigator.pop(sheet, 'rename')),
          M3SheetRow(
              icon: Icons.delete_outline_rounded,
              label: 'Delete',
              danger: true,
              onTap: () => Navigator.pop(sheet, 'delete')),
        ]),
      ]),
    );
    if (!mounted) return;
    if (action == 'delete') {
      _eq.deleteUserPreset(preset.id);
    } else if (action == 'rename') {
      final name = await m3AskName(context,
          title: 'Rename preset', initial: preset.name);
      if (name != null) _eq.renameUserPreset(preset.id, name);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _eq,
        builder: (context, _) => _page(context),
      );

  Widget _page(BuildContext context) {
    final eq = _eq;
    final p = eq.profile;
    final caps = eq.capabilities;
    final available = eq.isPlatformAvailable;
    final on = eq.isEnabled;
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final min = available ? caps.minDb : -12.0;
    final max = available ? caps.maxDb : 12.0;
    final headroom = eq.headroomDb;
    String num1(double v) =>
        v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);
    final blurb = switch (eq.currentPresetId) {
      'custom' => 'Your own curve',
      final id when id.startsWith('user:') => 'Saved by you',
      final id => presetById(id)?.blurb ?? '',
    };

    Widget note(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
          child: Text(text,
              style: type.baseline.bodySmall!
                  .copyWith(color: scheme.onSurfaceVariant)),
        );

    Widget chip(String id, String name, {UserEqPreset? user}) {
      final c = M3Chip(
        key: ValueKey('preset_$id'),
        label: name,
        selected: p.presetId == id,
        onSelected: available
            ? (_) {
                _ensureOn();
                eq.selectPreset(id);
              }
            : null,
      );
      if (user == null) return c;
      return Semantics(
        onLongPressHint: 'Rename or delete',
        onLongPress: () => _presetMenu(user),
        child: GestureDetector(
            onLongPress: () => _presetMenu(user), child: c),
      );
    }

    Widget shaping(
      String title,
      String label,
      String detail,
      double value,
      double lo,
      double hi,
      ValueChanged<double> set, {
      bool supported = true,
    }) =>
        M3SettingBlock(
          title: '$title: ${supported ? label : 'Not supported'}',
          detail: detail,
          child: M3Slider(
            value: value.clamp(lo, hi),
            min: lo,
            max: hi,
            centred: lo < 0,
            step: hi > 1 ? 0.5 : 0.05,
            semanticLabel: title,
            format: (v) => hi > 1 ? formatDb(v) : '${(v * 100).round()}%',
            onChanged: available && supported
                ? (v) {
                    _ensureOn();
                    set(v);
                  }
                : null,
          ),
        );

    return M3Page(
      title: 'Equalizer',
      subtitle: available ? caps.summary : 'Not available on this phone',
      actions: [
        M3Switch(
          value: on,
          semanticLabel: 'Equalizer',
          onChanged: available
              ? (v) {
                  eq.setEnabled(v);
                }
              : null,
        ),
        const SizedBox(width: 8),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!available)
                note('No equalizer on this phone. Its audio system does not '
                    'offer one to apps. Playback is unaffected.'),
              if (available && on && !eq.engineHealthy)
                note("Couldn't reach the audio effect."),
              if (available && !on)
                note('Touch a slider or a preset to switch on.'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius:
                        BorderRadius.circular(M3Corners.extraLarge),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: M3EqBands(
                      bands: eq.bands,
                      gains: p.gains,
                      min: min,
                      max: max,
                      onChanged: available
                          ? (i, v) {
                              _ensureOn();
                              eq.setBandGain(i, v);
                            }
                          : null,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    _Compare(
                      held: eq.bypass,
                      enabled: available && on,
                      onHold: eq.setBypass,
                      onTapped: () {
                        eq.setBypass(true);
                        _compare?.cancel();
                        _compare = Timer(const Duration(seconds: 2),
                            () => eq.setBypass(false));
                      },
                    ),
                    M3Button(
                      label: 'Reset',
                      icon: Icons.restart_alt_rounded,
                      variant: M3ButtonVariant.tonal,
                      onPressed:
                          available && !p.isNeutral ? () => eq.reset() : null,
                    ),
                    M3Button(
                      label: 'Save',
                      icon: Icons.bookmark_add_outlined,
                      variant: M3ButtonVariant.tonal,
                      onPressed: available && !p.gains.every((g) => g == 0)
                          ? _save
                          : null,
                    ),
                  ],
                ),
              ),
              M3SectionHeading('Presets', subtitle: blurb),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (p.isCustom) chip('custom', 'Custom'),
                    for (final u in eq.userPresets)
                      chip(u.presetId, u.name, user: u),
                    for (final d in kEqPresets) chip(d.id, d.name),
                  ],
                ),
              ),
              const M3SectionHeading('Sound shaping'),
              M3SettingsGroup(children: [
                shaping(
                  'Pre-amp',
                  formatDb(p.preampDb),
                  'Overall level before the bands. Cut it if a boost sounds '
                      'harsh',
                  p.preampDb,
                  -EqProfile.maxPreamp,
                  EqProfile.maxPreamp,
                  eq.setPreamp,
                ),
                M3SettingSwitch(
                  title: 'Prevent clipping',
                  subtitle: p.autoHeadroom
                      ? (headroom > 0
                          ? 'Lowering everything by ${num1(headroom)} dB so '
                              "boosts can't distort"
                          : 'On. Nothing needs lowering right now')
                      : 'Off. Large boosts can distort',
                  value: p.autoHeadroom,
                  onChanged: available
                      ? (v) {
                          _ensureOn();
                          eq.setAutoHeadroom(v);
                        }
                      : null,
                ),
                shaping(
                  'Loudness boost',
                  p.loudnessDb == 0 ? 'Off' : '+${num1(p.loudnessDb)} dB',
                  'Brings quiet music up with a soft limiter',
                  p.loudnessDb,
                  0,
                  EqProfile.maxLoudness,
                  eq.setLoudness,
                  supported: caps.loudness,
                ),
                shaping(
                  'Bass boost',
                  p.bassBoost == 0 ? 'Off' : '${(p.bassBoost * 100).round()}%',
                  "Extra low end from the phone's own bass engine",
                  p.bassBoost,
                  0,
                  1,
                  eq.setBassBoost,
                  supported: caps.bassBoost,
                ),
                shaping(
                  'Spatial widening',
                  p.virtualizer == 0
                      ? 'Off'
                      : '${(p.virtualizer * 100).round()}%',
                  'Opens up the stereo image. Best on headphones',
                  p.virtualizer,
                  0,
                  1,
                  eq.setVirtualizer,
                  supported: caps.virtualizer,
                ),
              ]),
              const M3SectionHeading('Output'),
              M3SettingsGroup(children: [
                M3SettingRow(
                  leading: M3TonalIcon(_outputIcon(eq.outputKey), tone: 1),
                  title: 'Playing through',
                  subtitle: eq.outputName,
                ),
                M3SettingSwitch(
                  title: 'Separate settings per output',
                  subtitle: eq.perOutput
                      ? 'Speaker, wired and Bluetooth each keep their own curve'
                      : 'One curve for every output',
                  value: eq.perOutput,
                  onChanged: available ? eq.setPerOutput : null,
                ),
                if (eq.perOutput) _Outputs(current: eq.outputKey),
              ]),
              note(available
                  ? "The equalizer runs in your phone's audio system, so it "
                      'works on everything you play. Some phones limit bass '
                      'boost or spatial widening; those controls say so. While '
                      'it is on, the phone cannot use its low-power audio path, '
                      'so battery use is slightly higher.'
                  : "This screen will light up on a phone that supports it."),
            ],
          ),
        ),
      ],
    );
  }

  static IconData _outputIcon(String key) => switch (key) {
        'bluetooth' => Icons.bluetooth_audio_rounded,
        'wired' => Icons.headphones_rounded,
        _ => Icons.speaker_phone_rounded,
      };
}

/// Hold to hear the original. A tap from a screen reader plays it for a while.
class _Compare extends StatelessWidget {
  const _Compare({
    required this.held,
    required this.enabled,
    required this.onHold,
    required this.onTapped,
  });

  final bool held;
  final bool enabled;
  final ValueChanged<bool> onHold;
  final VoidCallback onTapped;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: enabled,
        label: 'Hold to compare with the original sound',
        onTap: enabled ? onTapped : null,
        excludeSemantics: true,
        child: Listener(
          onPointerDown: enabled ? (_) => onHold(true) : null,
          onPointerUp: (_) => onHold(false),
          onPointerCancel: (_) => onHold(false),
          child: IgnorePointer(
            child: M3Button(
              label: held ? 'Hearing the original' : 'Hold to compare',
              icon: Icons.hearing_rounded,
              variant: held ? M3ButtonVariant.filled : M3ButtonVariant.tonal,
              onPressed: enabled ? () {} : null,
            ),
          ),
        ),
      );
}

/// The bands: one vertical slider each, moving to new gains on springs, with a
/// curve painted through their handles.
class M3EqBands extends StatefulWidget {
  const M3EqBands({
    super.key,
    required this.bands,
    required this.gains,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final List<EqBand> bands;
  final List<double> gains;
  final double min;
  final double max;
  final void Function(int band, double gain)? onChanged;

  static const double sliderHeight = 200;

  @override
  State<M3EqBands> createState() => M3EqBandsState();
}

class M3EqBandsState extends State<M3EqBands> with TickerProviderStateMixin {
  final List<M3Spring> springs = [];
  late M3Motion _motion;
  int? _dragging;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    _sync();
  }

  @override
  void didUpdateWidget(M3EqBands oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  double _gain(int i) => i < widget.gains.length ? widget.gains[i] : 0;

  void _sync() {
    while (springs.length > widget.bands.length) {
      springs.removeLast().dispose();
    }
    while (springs.length < widget.bands.length) {
      springs.add(M3Spring(vsync: this, value: _gain(springs.length)));
    }
    for (var i = 0; i < springs.length; i++) {
      final spring = springs[i];
      if (_motion.reduced || _dragging == i) {
        spring.jumpTo(_gain(i));
      } else if (spring.target != _gain(i)) {
        spring.animateTo(_gain(i), _motion.spatialDefault);
      }
    }
  }

  @override
  void dispose() {
    for (final s in springs) {
      s.dispose();
    }
    super.dispose();
  }

  static String _hz(double hz) => hz >= 1000
      ? '${(hz / 1000).toStringAsFixed(hz >= 10000 || hz % 1000 == 0 ? 0 : 1)}k'
      : '${hz.round()}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final style =
        type.baseline.labelMedium!.copyWith(color: scheme.onSurfaceVariant);
    final onChanged = widget.onChanged;
    return LayoutBuilder(builder: (context, box) {
      final count = widget.bands.length;
      // Never narrower than a finger; many bands scroll.
      final width = box.maxWidth / count < 48 ? count * 48.0 : box.maxWidth;
      final row = SizedBox(
        width: width,
        child: Column(
          children: [
            SizedBox(
              height: M3EqBands.sliderHeight,
              child: Stack(
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: Center(
                            child: ValueListenableBuilder<double>(
                              valueListenable: springs[i],
                              builder: (context, value, _) => M3Slider(
                                axis: Axis.vertical,
                                centred: true,
                                min: widget.min,
                                max: widget.max,
                                step: 0.5,
                                value: value.clamp(widget.min, widget.max),
                                format: formatDb,
                                semanticLabel:
                                    '${_hz(widget.bands[i].centerHz)} hertz',
                                onChangeStart: (_) => _dragging = i,
                                onChangeEnd: (_) => _dragging = null,
                                onChanged: onChanged == null
                                    ? null
                                    : (v) => onChanged(i, v),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('eq_curve'),
                        painter: _Curve(
                          springs,
                          widget.min,
                          widget.max,
                          scheme.tertiary,
                          Directionality.of(context) == TextDirection.rtl,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final band in widget.bands)
                  Expanded(
                    child: ExcludeSemantics(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(_hz(band.centerHz), style: style),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
      return width > box.maxWidth
          ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: row)
          : row;
    });
  }
}

/// A smooth line through the handles of the sliders.
class _Curve extends CustomPainter {
  _Curve(this.springs, this.min, this.max, this.color, this.rtl)
      : super(repaint: Listenable.merge(springs));

  final List<M3Spring> springs;
  final double min;
  final double max;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (springs.isEmpty) return;
    final step = size.width / springs.length;
    final points = [
      for (var i = 0; i < springs.length; i++)
        Offset(
          rtl ? size.width - step * (i + 0.5) : step * (i + 0.5),
          // Where the slider puts its handle.
          size.height -
              2 -
              (size.height - 4) *
                  ((springs[i].value - min) / (max - min)).clamp(0.0, 1.0),
        ),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i + 1 < points.length; i++) {
      final before = points[i == 0 ? 0 : i - 1];
      final a = points[i];
      final b = points[i + 1];
      final after = points[i + 2 < points.length ? i + 2 : i + 1];
      final c1 = a + (b - before) / 6;
      final c2 = b - (after - a) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, b.dx, b.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Curve old) => true;
}

/// The outputs that keep their own curve, the one in use filled in.
class _Outputs extends StatelessWidget {
  const _Outputs({required this.current});

  final String current;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    Widget tile(String key, String label) {
      final on = key == current;
      final ink =
          on ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
      return Expanded(
        child: MergeSemantics(
          child: Semantics(
            selected: on,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: on
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(
                    on ? M3Corners.extraLarge : M3Corners.medium),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    Icon(_M3EqualizerPageState._outputIcon(key), color: ink),
                    const SizedBox(height: 4),
                    Text(label,
                        textAlign: TextAlign.center,
                        style: type.baseline.labelMedium!.copyWith(color: ink)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          tile('speaker', 'Speaker'),
          const SizedBox(width: 8),
          tile('wired', 'Wired'),
          const SizedBox(width: 8),
          tile('bluetooth', 'Bluetooth'),
        ],
      ),
    );
  }
}
