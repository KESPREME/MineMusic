import 'package:flutter/material.dart';

import 'm3_slider.dart';

/// The volume, as a slider with a speaker inside its track.
class M3VolumeSlider extends StatelessWidget {
  const M3VolumeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.semanticLabel = 'Volume',
    this.held = false,
    this.quiet = false,
  });

  /// 0 to 1.
  final double value;

  /// Null disables the slider.
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final String semanticLabel;

  /// Shows the pressed look with no finger, for the gallery.
  final bool held;

  /// Beside something that matters more, such as the play button.
  final bool quiet;

  @override
  Widget build(BuildContext context) => M3Slider(
        value: value,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
        semanticLabel: semanticLabel,
        held: held,
        quiet: quiet,
        // Thick enough to hold the icon.
        trackThickness: 24,
        icon: value <= 0
            ? Icons.volume_off_rounded
            : value < 0.5
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
      );
}
