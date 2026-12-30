import 'package:flutter/material.dart';

import '../../components/m3_button_group.dart';
import '../../components/m3_tone.dart';
import '../../tokens/m3_corners.dart';
import '../gallery_finger.dart';

class M3ButtonGroupSection extends StatefulWidget {
  const M3ButtonGroupSection({super.key});

  @override
  State<M3ButtonGroupSection> createState() => _M3ButtonGroupSectionState();
}

class _M3ButtonGroupSectionState extends State<M3ButtonGroupSection> {
  bool _playing = false;

  void _toggle() => setState(() => _playing = !_playing);

  static List<M3GroupButton> _icons(VoidCallback? onPressed) => [
        for (final (icon, name) in const [
          (Icons.shuffle, 'Shuffle'),
          (Icons.favorite_border, 'Like'),
          (Icons.playlist_add, 'Add to playlist'),
          (Icons.more_horiz, 'More'),
        ])
          M3GroupButton(icon: icon, semanticLabel: name, onPressed: onPressed),
      ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: M3Corners.medium);
    void nothing() {}
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Button groups', style: text.headlineSmall),
        gap,
        // The tape presses previous, play and next in turn.
        GalleryFinger(
          at: const Alignment(-0.8, 0),
          period: 3,
          child: GalleryFinger(
            period: 3,
            phase: 1,
            child: GalleryFinger(
              at: const Alignment(0.8, 0),
              period: 3,
              phase: 2,
              child: M3TransportGroup(
                playing: _playing,
                onPrevious: nothing,
                onPlayPause: _toggle,
                onNext: nothing,
              ),
            ),
          ),
        ),
        gap,
        M3TransportGroup(
          playing: true,
          loading: true,
          height: 56,
          onPrevious: nothing,
          onPlayPause: nothing,
          onNext: null,
        ),
        gap,
        GalleryFinger(
          at: const Alignment(-0.25, 0),
          child: M3ButtonGroup(buttons: _icons(nothing)),
        ),
        gap,
        M3ButtonGroup(height: 40, buttons: _icons(null)),
        gap,
        M3ButtonGroup(buttons: [
          M3GroupButton(
              icon: Icons.play_arrow,
              label: 'Play',
              tone: M3Tone.primary,
              onPressed: nothing),
          M3GroupButton(
              icon: Icons.download,
              label: 'Download everything for later',
              onPressed: nothing),
        ]),
        gap,
        Directionality(
          textDirection: TextDirection.rtl,
          child: M3ButtonGroup(buttons: _icons(nothing)),
        ),
      ],
    );
  }
}
