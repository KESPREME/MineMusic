import 'package:flutter/foundation.dart';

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
