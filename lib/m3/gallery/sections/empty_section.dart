import 'package:flutter/material.dart';

import '../../components/m3_empty.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Empty and error states; each beat plays the entrance again.
class EmptySection extends StatelessWidget {
  const EmptySection({super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('Empty states',
                style: M3Type.of(context).emphasized.titleMedium),
          ),
          ValueListenableBuilder<int>(
            valueListenable: GalleryTape.of(context),
            builder: (context, beat, _) => Column(
              key: ValueKey(beat),
              children: [
                M3Empty(
                  icon: Icons.favorite_border_rounded,
                  title: 'No liked songs yet',
                  message: 'Tap the heart on a song and it lands here.',
                  actionLabel: 'Find music',
                  onAction: () {},
                ),
                M3Empty.error(
                  title: 'Could not load this page',
                  message: 'Check the connection and try again.',
                  actionLabel: 'Retry',
                  onAction: () {},
                ),
                const Directionality(
                  textDirection: TextDirection.rtl,
                  child: M3Empty(
                      icon: Icons.queue_music_rounded, title: 'القائمة فارغة'),
                ),
              ],
            ),
          ),
        ],
      );
}
