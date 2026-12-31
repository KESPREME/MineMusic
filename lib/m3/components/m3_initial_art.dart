import 'package:flutter/material.dart';

import '../tokens/m3_type.dart';

/// The picture of something that has none: its initials on a tone of the
/// scheme, the same for the same [text] every time. Fills its box, and says
/// nothing: the name is always beside it.
class M3InitialArt extends StatelessWidget {
  const M3InitialArt({super.key, required this.text});

  final String text;

  static final RegExp _mark = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// The first letter or digit of each of the first two words that have one.
  static String _initials(String text) => text
      .split(RegExp(r'\s+'))
      .map((word) => word.characters.where(_mark.hasMatch).firstOrNull)
      .nonNulls
      .take(2)
      .join()
      .toUpperCase();

  /// FNV-1a: unlike `hashCode`, the same from one run to the next.
  static int _hash(String text) {
    var hash = 0x811c9dc5;
    for (final unit in text.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (fill, ink) = switch (_hash(text) % 3) {
      0 => (scheme.primaryContainer, scheme.onPrimaryContainer),
      1 => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      _ => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
    };
    final letters = _initials(text);
    return ExcludeSemantics(child: ColoredBox(
      color: fill,
      child: LayoutBuilder(
        builder: (context, box) {
          final side = box.biggest.shortestSide;
          return Center(
            child: letters.isEmpty
                ? Icon(Icons.music_note_rounded, size: side / 2, color: ink)
                // Sized by the box, not by the reader's text size.
                : Text(
                    letters,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: M3Type.of(context)
                        .emphasized
                        .titleMedium!
                        .copyWith(color: ink, fontSize: side * .36, height: 1),
                  ),
          );
        },
      ),
    ));
  }
}
