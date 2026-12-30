import 'package:flutter/material.dart';

import '../../components/m3_mini_player.dart';
import '../../theme/m3_theme.dart';
import '../../tokens/m3_color.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Every state of the mini player. Swipe one to change songs.
class M3MiniPlayerSection extends StatefulWidget {
  const M3MiniPlayerSection({super.key});

  @override
  State<M3MiniPlayerSection> createState() => _M3MiniPlayerSectionState();
}

class _M3MiniPlayerSectionState extends State<M3MiniPlayerSection> {
  static const List<(String, String)> _songs = [
    ('Northern Lights', 'The Quiet Hours'),
    ('A much longer title, the kind that never fits on one line', 'Many People'),
    ('Paper Boats', 'June Harbour'),
  ];

  ValueNotifier<int>? _beat;
  final ValueNotifier<double> _progress = ValueNotifier(0.2);
  int _song = 0;
  bool _playing = true;

  void _onBeat() {
    _progress.value = (_progress.value + 0.1) % 1;
    setState(() => _playing = _beat!.value.isEven);
  }

  void _skip(int by) =>
      setState(() => _song = (_song + by) % _songs.length);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    _progress.dispose();
    super.dispose();
  }

  Widget _mini({bool? playing, bool skips = true, Widget? bar}) {
    final (title, artist) = _songs[_song];
    return Builder(
      builder: (context) => M3MiniPlayer(
        title: title,
        artist: artist,
        playing: playing ?? _playing,
        cover: ColoredBox(color: Theme.of(context).colorScheme.tertiary),
        progress: _progress,
        progressBar: bar,
        onTap: () {},
        onPlayPause: () => setState(() => _playing = !_playing),
        onNext: skips ? () => _skip(1) : null,
        onPrevious: skips ? () => _skip(-1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final type = M3Type.of(context);
    Widget caption(String text) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(text, style: type.emphasized.titleSmall),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        caption('Playing and paused (swipe it)'),
        _mini(),
        caption('Tinted by another cover'),
        M3AlbumTheme(
          scheme: schemeFromSeed(
              M3Color.sampleTeal, Theme.of(context).brightness),
          child: _mini(playing: false),
        ),
        caption('Nothing to skip to'),
        _mini(skips: false),
        caption('Another progress bar in the slot'),
        _mini(bar: const LinearProgressIndicator(value: 0.6)),
        caption('Right to left'),
        Directionality(textDirection: TextDirection.rtl, child: _mini()),
      ],
    );
  }
}
