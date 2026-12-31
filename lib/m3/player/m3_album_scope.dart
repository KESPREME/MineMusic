import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';

import '../../models/next_song.dart';
import '../../providers/music_provider.dart';
import '../../providers/theme_provider.dart';
import '../theme/m3_theme.dart';
import '../tokens/m3_color.dart';

/// Whether pictures colour what they belong to: with "Dynamic colours" off the
/// accent is used everywhere.
bool m3PictureColours(BuildContext context) => context
    .select<ThemeProvider?, bool>((t) => t?.isDynamicColorEnabled ?? true);

/// Colours [child] by the cover of the playing song. Until the cover has been
/// read, the colours of the app stay.
class M3AlbumScope extends StatefulWidget {
  const M3AlbumScope({super.key, required this.child});

  final Widget child;

  /// Whether the colours of [palette] are worked out. For tests.
  @visibleForTesting
  static bool debugKnows(PaletteGenerator palette) => _M3AlbumScopeState._known
      .any((known) => identical(known.palette, palette));

  @override
  State<M3AlbumScope> createState() => _M3AlbumScopeState();
}

class _M3AlbumScopeState extends State<M3AlbumScope> {
  /// The last few worked out, for every scope on screen: the playing cover's,
  /// the one before and the one read ahead. Newest last.
  static final List<
          ({PaletteGenerator palette, Brightness brightness, ColorScheme scheme})>
      _known = [];
  static const int _kept = 4;

  static ColorScheme _of(PaletteGenerator palette, Brightness brightness) {
    final at = _known.indexWhere((known) =>
        identical(known.palette, palette) && known.brightness == brightness);
    if (at >= 0) {
      final known = _known.removeAt(at);
      _known.add(known);
      return known.scheme;
    }
    final (:seed, :monochrome) = seedFromPalette(palette.paletteColors);
    final scheme = schemeFromSeed(seed, brightness, monochrome: monochrome);
    _known.add((palette: palette, brightness: brightness, scheme: scheme));
    if (_known.length > _kept) _known.removeAt(0);
    return scheme;
  }

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    final palette = context
        .select<MusicProvider, PaletteGenerator?>((p) => p.paletteGenerator);
    final coloured = m3PictureColours(context);
    final colors = Theme.of(context).colorScheme;
    return ValueListenableBuilder<NextSong?>(
      valueListenable: music.nextSong,
      child: widget.child,
      builder: (context, next, child) {
        // Worked out ahead, so that the frame of the change does not have to.
        if (next?.palette case final ahead? when coloured) {
          _of(ahead, colors.brightness);
        }
        return M3AlbumTheme(
          scheme: palette == null || !coloured
              ? colors
              : _of(palette, colors.brightness),
          child: child!,
        );
      },
    );
  }
}
