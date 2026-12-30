import 'package:flutter/material.dart';

import '../../services/lyrics/lyric_sub_line.dart';
import '../components/m3_buttons.dart';
import '../components/m3_spring_value.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// Romanize, translate and source, floating over the words.
class M3LyricsControls extends StatelessWidget {
  const M3LyricsControls({
    super.key,
    required this.transforms,
    required this.mode,
    required this.loading,
    required this.onToggle,
    required this.onSource,
  });

  /// False where there are no words to romanize or translate.
  final bool transforms;

  final SubLineMode mode;
  final SubLineMode? loading;
  final ValueChanged<SubLineMode> onToggle;
  final VoidCallback onSource;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget toggle(SubLineMode of, IconData icon, String label, String busy) =>
        M3IconButton(
          icon: loading == of ? Icons.hourglass_top_rounded : icon,
          semanticLabel: loading == of ? busy : label,
          selected: mode == of,
          variant: M3IconButtonVariant.filled,
          onPressed: () => onToggle(of),
        );

    return Material(
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (transforms) ...[
              toggle(SubLineMode.romanized, Icons.abc_rounded, 'Romanize',
                  'Romanizing'),
              toggle(SubLineMode.translated, Icons.translate_rounded,
                  'Translate', 'Translating'),
            ],
            M3IconButton(
              icon: Icons.layers_outlined,
              semanticLabel: 'Lyrics source',
              onPressed: onSource,
            ),
          ],
        ),
      ),
    );
  }
}

/// The way back to the sung line. Springs in when [visible].
class M3LyricsResume extends StatefulWidget {
  const M3LyricsResume({
    super.key,
    required this.visible,
    required this.label,
    required this.onPressed,
  });

  final bool visible;
  final String label;
  final VoidCallback onPressed;

  @override
  State<M3LyricsResume> createState() => _M3LyricsResumeState();
}

class _M3LyricsResumeState extends State<M3LyricsResume>
    with TickerProviderStateMixin {
  late final M3Spring _size = M3Spring(vsync: this);
  late final M3Spring _fade = M3Spring(vsync: this);

  void _drive() {
    final motion = M3Motion.of(context);
    final target = widget.visible ? 1.0 : 0.0;
    _size.drive(target, motion.spatialFast, motion);
    _fade.drive(target, motion.effectsDefault, motion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _drive();
  }

  @override
  void didUpdateWidget(M3LyricsResume oldWidget) {
    super.didUpdateWidget(oldWidget);
    _drive();
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_size, _fade]),
        builder: (context, child) {
          if (!widget.visible && _fade.value <= 0) {
            return const SizedBox.shrink();
          }
          return IgnorePointer(
            ignoring: !widget.visible,
            child: ExcludeSemantics(
              excluding: !widget.visible,
              child: Opacity(
                opacity: _fade.value.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: .8 + .2 * _size.value,
                  child: child,
                ),
              ),
            ),
          );
        },
        child: M3Button(
          label: widget.label,
          icon: Icons.my_location_rounded,
          variant: M3ButtonVariant.tonal,
          onPressed: widget.onPressed,
        ),
      );
}
