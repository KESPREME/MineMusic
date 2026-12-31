// Reading Apple's public answers. Pure Dart: it runs in a background isolate.

import 'dart:convert';
import 'dart:typed_data';

import '../../utils/album_match.dart';
import 'artist_art.dart';

const String _accented =
    'àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňòóôõöøōŏőŕŗřśŝşšţťŧ'
    'ùúûüũūŭůűųŵýÿŷźżž';
const String _bare =
    'aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnoooooooooorrrssssttt'
    'uuuuuuuuuuwyyyzzz';

String _unaccented(String s) {
  final out = StringBuffer();
  for (final rune in s.toLowerCase().runes) {
    // Accents written as marks of their own.
    if (rune >= 0x300 && rune <= 0x36f) continue;
    final char = String.fromCharCode(rune);
    final at = _accented.indexOf(char);
    out.write(at < 0 ? char : _bare[at]);
  }
  return out.toString();
}

/// A name as it is compared: no case, accents, spaces or punctuation. A dollar
/// sign is the letter it stands for.
String foldName(String name) => _unaccented(name)
    .replaceAll(r'$', 's')
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), '');

final RegExp _featuring = RegExp(
    r'\s*[\(\[]\s*(feat|ft|featuring|with)\b[^\)\]]*[\)\]]',
    caseSensitive: false);

/// A song or release title as it is compared: any edition of it, and whoever
/// is featured left out.
String titleKey(String title) =>
    releaseTitle(_unaccented(title.replaceAll(_featuring, '')));

const String _scriptOpen = 'id="serialized-server-data">';

/// The art on an artist page, or null if it holds none that can be read.
ArtistArt? parseArtistPage(Uint8List page) {
  try {
    final html = utf8.decode(page, allowMalformed: true);
    final at = html.indexOf(_scriptOpen);
    if (at < 0) return null;
    final end = html.indexOf('</script>', at);
    if (end < 0) return null;
    final header =
        _header(jsonDecode(html.substring(at + _scriptOpen.length, end)));
    if (header == null) return null;

    final photo = _picture(header['artwork']) ??
        _picture(header['colorBackdropArtwork']);
    final logo = _picture(header['artistLogo']);
    if (photo == null && logo == null) return null;
    return ArtistArt(
      photo: photo?.url,
      photoWidth: photo?.width,
      photoHeight: photo?.height,
      logo: logo?.url,
      logoWidth: logo?.width,
      logoHeight: logo?.height,
      background: photo?.background,
      textColor: photo?.textColor,
      keyColor: photo?.keyColor,
    );
  } catch (_) {
    return null;
  }
}

/// The object that describes the artist at the top of the page.
Map? _header(Object? root) {
  final waiting = <Object?>[root];
  Map? byShape;
  for (var i = 0; i < waiting.length; i++) {
    final node = waiting[i];
    if (node is Map) {
      final items = node['items'];
      if (node['itemKind'] == 'artistDetailHeader' &&
          items is List &&
          items.isNotEmpty &&
          items.first is Map) {
        return items.first as Map;
      }
      if (node.containsKey('artistLogo') ||
          node.containsKey('colorBackdropArtwork')) {
        byShape ??= node;
      }
      waiting.addAll(node.values);
    } else if (node is List) {
      waiting.addAll(node);
    }
  }
  return byShape;
}

typedef _Picture = ({
  String url,
  int width,
  int height,
  int? background,
  int? textColor,
  int? keyColor,
});

_Picture? _picture(Object? artwork) {
  if (artwork is! Map) return null;
  final d = artwork['dictionary'];
  if (d is! Map) return null;
  final url = d['url'], width = d['width'], height = d['height'];
  if (url is! String || width is! int || height is! int) return null;
  if (width <= 0 || height <= 0) return null;
  // Apple's own picture servers only.
  final host = Uri.tryParse(url.split('{').first);
  if (host == null ||
      host.scheme != 'https' ||
      !host.host.endsWith('.mzstatic.com')) {
    return null;
  }
  int? colour(Object? hex) {
    final value = hex is String && hex.length == 6
        ? int.tryParse(hex, radix: 16)
        : null;
    return value == null ? null : 0xFF000000 | value;
  }

  return (
    url: url,
    width: width,
    height: height,
    background: colour(d['bgColor']),
    textColor: colour(d['textColor1']),
    keyColor: colour(d['keyColor']),
  );
}
