import 'package:flutter/material.dart';

import '../../components/m3_carousel.dart';
import '../gallery_tape.dart';
import 'shaped_art_section.dart';

const _titles = [
  'Blue Hour',
  'A very long album title that will not fit on one line',
  'Paper Boats',
  'Night Bus',
  'Salt',
  'Orchard',
  'Low Tide',
  'Kite',
];

/// The three carousel layouts and a right to left one. On the tape every beat
/// brings the next item to the front.
class CarouselSection extends StatefulWidget {
  const CarouselSection({super.key});

  @override
  State<CarouselSection> createState() => _CarouselSectionState();
}

class _CarouselSectionState extends State<CarouselSection> {
  final _keys = List.generate(4, (_) => GlobalKey<M3CarouselState>());
  ValueNotifier<int>? _beat;
  String _opened = 'Nothing opened yet';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  void _onBeat() {
    // Forward three, then home again.
    for (final key in _keys) {
      key.currentState?.animateToItem(_beat!.value % 4);
    }
  }

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  Widget _carousel(int which, M3CarouselLayout layout, {bool tappable = true}) {
    final scheme = Theme.of(context).colorScheme;
    final art = [
      GalleryArt(scheme.primary, scheme.tertiaryContainer),
      GalleryArt(scheme.tertiary, scheme.primaryContainer),
      GalleryArt(scheme.secondary, scheme.surfaceContainerHighest),
    ];
    return M3Carousel(
      key: _keys[which],
      layout: layout,
      itemCount: _titles.length,
      height: 180,
      semanticLabel: (i) => _titles[i],
      onTap: tappable
          ? (i) => setState(() => _opened = 'Opened ${_titles[i]}')
          : null,
      itemBuilder: (context, i) => Image(
        image: art[i % art.length],
        fit: BoxFit.cover,
        excludeFromSemantics: true,
      ),
      labelBuilder: (context, i) => DecoratedBox(
        decoration: ShapeDecoration(
          color: scheme.surfaceContainerHigh,
          shape: const StadiumBorder(),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            _titles[i],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(color: scheme.onSurface),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget caption(String words) => Padding(
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
          child: Text(words, style: text.labelLarge),
        );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Carousel', style: text.titleLarge),
          Text(_opened, style: text.bodyMedium),
          caption('Hero'),
          _carousel(0, M3CarouselLayout.hero),
          caption('Multi-browse'),
          _carousel(1, M3CarouselLayout.multiBrowse),
          caption('Uncontained, not tappable'),
          _carousel(2, M3CarouselLayout.uncontained, tappable: false),
          caption('Right to left'),
          Directionality(
            textDirection: TextDirection.rtl,
            child: _carousel(3, M3CarouselLayout.multiBrowse),
          ),
        ],
      ),
    );
  }
}
