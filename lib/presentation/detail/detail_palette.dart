import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../design/tokens/motion.dart';
import '../../utils/artwork_palette_resolver.dart';
import 'detail_page_loader.dart';

/// The colours of a detail page: those of the newest picture asked for.
///
/// A palette already in the cache is taken at once. One that has to be read from
/// the picture is dropped if another picture was asked for meanwhile. It does
/// not wait for the page to arrive: what paints by it (the ground, the wash)
/// takes it on the way in. What has to be built again for it waits, by [built].
class DetailPalette extends ChangeNotifier {
  DetailPalette(this._entrance);

  /// Test seam: replaces reading the colours out of a picture.
  @visibleForTesting
  static Future<ArtworkPalette> Function(String url)? debugResolve;

  /// Before a picture has been read: the page's own dark and white, and nothing
  /// that could pass for one of the picture's colours.
  static final ArtworkPalette neutral = ArtworkPalette(
    background: ArtworkPalette.defaultDark.background,
    wash: ArtworkPalette.defaultDark.wash,
    elevated: ArtworkPalette.defaultDark.elevated,
    accent: const Color(0xFFFFFFFF),
    onBackground: ArtworkPalette.defaultDark.onBackground,
    onBackgroundVariant: ArtworkPalette.defaultDark.onBackgroundVariant,
    divider: ArtworkPalette.defaultDark.divider,
  );

  final RouteEntrance _entrance;

  /// Calls [rebuild] for new colours: at once, or as the page arrives if it is
  /// still on its way.
  void built(VoidCallback rebuild) {
    addListener(() {
      if (_entrance.arrived) {
        rebuild();
      } else if (!_waiting) {
        _waiting = true;
        _entrance.done.then((_) {
          _waiting = false;
          if (!_disposed) rebuild();
        });
      }
    });
  }

  bool _waiting = false;
  ArtworkPalette _value = neutral;
  String? _url;
  int _generation = 0;
  bool _disposed = false;

  ArtworkPalette get value => _value;

  void show(String? url) {
    if (url == null || url.isEmpty || url == _url) return;
    _url = url;
    final generation = ++_generation;
    final cached = ArtworkPaletteResolver.getCached(url);
    // The resolver's stand-in for an unreadable picture is not its colours.
    if (cached != null && cached != ArtworkPalette.defaultDark) {
      _set(cached);
      return;
    }
    (debugResolve ?? ArtworkPaletteResolver.resolve)(url).then((palette) {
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

  /// [color] for the page, if no picture has given it colours.
  void seed(Color color) {
    if (identical(_value, neutral)) {
      _set(ArtworkPaletteResolver.fromColors(color));
    }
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
        _to = _palette.value,
        _fromTint = _tintOf(_palette.value) {
    _clock = AnimationController(vsync: vsync, duration: Motion.colour, value: 1)
      ..addListener(notifyListeners);
    _palette.addListener(_retarget);
  }

  final DetailPalette _palette;
  late final AnimationController _clock;
  ArtworkPalette _from;
  ArtworkPalette _to;

  double _fromTint;

  /// Reduced motion: the new colours at once.
  bool still = false;

  static double _tintOf(ArtworkPalette p) => identical(p, DetailPalette.neutral) ? 0 : 1;

  double get _eased => _clock.value >= 1 ? 1 : Motion.standard.transform(_clock.value);

  /// How far the page has taken on the picture's colours: 0 while neutral, 1
  /// once it has them.
  double get tint => lerpDouble(_fromTint, _tintOf(_to), _eased)!;

  @override
  ArtworkPalette get value => _clock.value >= 1 ? _to : _lerp(_from, _to, _eased);

  void _retarget() {
    _fromTint = tint;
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
