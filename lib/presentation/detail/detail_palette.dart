import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../design/tokens/motion.dart';
import '../../utils/artwork_palette_resolver.dart';
import 'detail_page_loader.dart';

/// The colours of a detail page: those of the newest picture asked for.
///
/// A palette already in the cache is taken at once. One that has to be read from
/// the picture waits for the page to arrive, and is dropped if another picture
/// was asked for meanwhile.
class DetailPalette extends ChangeNotifier {
  DetailPalette(this._entrance);

  /// Test seam: replaces reading the colours out of a picture.
  @visibleForTesting
  static Future<ArtworkPalette> Function(String url)? debugResolve;

  final RouteEntrance _entrance;
  ArtworkPalette _value = ArtworkPalette.defaultDark;
  String? _url;
  int _generation = 0;
  bool _disposed = false;

  ArtworkPalette get value => _value;

  void show(String? url) {
    if (url == null || url.isEmpty || url == _url) return;
    _url = url;
    final generation = ++_generation;
    final cached = ArtworkPaletteResolver.getCached(url);
    if (cached != null) {
      _set(cached);
      return;
    }
    (debugResolve ?? ArtworkPaletteResolver.resolve)(url).then((palette) async {
      await _entrance.done;
      if (_disposed || generation != _generation) return;
      // The resolver's answer for a picture it could not read: keep the colours
      // on screen, and ask again if this picture is shown again.
      if (palette == ArtworkPalette.defaultDark) {
        _url = null;
        return;
      }
      _set(palette);
    });
  }

  void _set(ArtworkPalette palette) {
    if (palette == _value) return;
    _value = palette;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

ArtworkPalette _lerp(ArtworkPalette a, ArtworkPalette b, double t) => ArtworkPalette(
      background: Color.lerp(a.background, b.background, t)!,
      wash: Color.lerp(a.wash, b.wash, t)!,
      elevated: Color.lerp(a.elevated, b.elevated, t)!,
      accent: Color.lerp(a.accent, b.accent, t)!,
      onBackground: Color.lerp(a.onBackground, b.onBackground, t)!,
      onBackgroundVariant: Color.lerp(a.onBackgroundVariant, b.onBackgroundVariant, t)!,
      divider: Color.lerp(a.divider, b.divider, t)!,
    );

/// The colours to paint this frame: they ease from those on screen to the newest
/// of [DetailPalette] over [Motion.colour].
///
/// For painters only. The wash behind the page and the fade at the foot of its
/// header both read this one value, so they stay equal where they meet.
class DetailPaletteFade extends ChangeNotifier implements ValueListenable<ArtworkPalette> {
  DetailPaletteFade(this._palette, TickerProvider vsync)
      : _from = _palette.value,
        _to = _palette.value {
    _clock = AnimationController(vsync: vsync, duration: Motion.colour, value: 1)
      ..addListener(notifyListeners);
    _palette.addListener(_retarget);
  }

  final DetailPalette _palette;
  late final AnimationController _clock;
  ArtworkPalette _from;
  ArtworkPalette _to;

  /// Reduced motion: the new colours at once.
  bool still = false;

  @override
  ArtworkPalette get value =>
      _clock.value >= 1 ? _to : _lerp(_from, _to, Motion.standard.transform(_clock.value));

  void _retarget() {
    _from = value;
    _to = _palette.value;
    if (still) {
      _clock.value = 1;
      notifyListeners();
    } else {
      _clock.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _palette.removeListener(_retarget);
    _clock.dispose();
    super.dispose();
  }
}
