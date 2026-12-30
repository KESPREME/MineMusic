import 'package:flutter/material.dart';

import '../../components/m3_play_pause.dart';
import '../../components/m3_tone.dart';
import '../../tokens/m3_corners.dart';
import '../gallery_finger.dart';

class M3PlayPauseSection extends StatefulWidget {
  const M3PlayPauseSection({super.key});

  @override
  State<M3PlayPauseSection> createState() => _M3PlayPauseSectionState();
}

class _M3PlayPauseSectionState extends State<M3PlayPauseSection> {
  bool _playing = false;

  void _toggle() => setState(() => _playing = !_playing);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Play button', style: text.headlineSmall),
        const SizedBox(height: M3Corners.medium),
        Wrap(
          spacing: M3Corners.large,
          runSpacing: M3Corners.large,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            GalleryFinger(
              child: M3PlayPause(playing: _playing, onPressed: _toggle),
            ),
            M3PlayPause(
              playing: !_playing,
              size: 136,
              tone: M3Tone.tertiaryContainer,
              onPressed: _toggle,
            ),
            M3PlayPause(
              playing: _playing,
              size: 56,
              tone: M3Tone.secondaryContainer,
              onPressed: _toggle,
            ),
            M3PlayPause(playing: true, loading: true, onPressed: _toggle),
            const M3PlayPause(playing: false, onPressed: null),
          ],
        ),
      ],
    );
  }
}
