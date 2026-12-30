import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../theme/m3_theme.dart';
import '../tokens/m3_color.dart';

/// Colours [child] by the cover of the playing song. Until the cover has been
/// read, the colours of the app stay.
class M3AlbumScope extends StatefulWidget {
  const M3AlbumScope({super.key, required this.child});

  final Widget child;

  @override
  State<M3AlbumScope> createState() => _M3AlbumScopeState();
}

class _M3AlbumScopeState extends State<M3AlbumScope> {
  static PaletteGenerator? _palette;
  static Brightness? _brightness;
  static ColorScheme? _scheme;

  /// Worked out once per cover, for every scope on screen.
  static ColorScheme _of(PaletteGenerator palette, Brightness brightness) {
    if (_scheme == null ||
        !identical(palette, _palette) ||
        brightness != _brightness) {
      final (:seed, :monochrome) = seedFromPalette(palette.paletteColors);
      _scheme = schemeFromSeed(seed, brightness, monochrome: monochrome);
      _palette = palette;
      _brightness = brightness;
    }
    return _scheme!;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context
        .select<MusicProvider, PaletteGenerator?>((p) => p.paletteGenerator);
    final colors = Theme.of(context).colorScheme;
    return M3AlbumTheme(
      scheme: palette == null ? colors : _of(palette, colors.brightness),
      child: widget.child,
    );
  }
}
