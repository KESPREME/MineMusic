import 'package:flutter/material.dart';

import '../../components/m3_connected_group.dart';
import '../../tokens/m3_corners.dart';
import '../gallery_tape.dart';

class M3ConnectedGroupSection extends StatefulWidget {
  const M3ConnectedGroupSection({super.key});

  @override
  State<M3ConnectedGroupSection> createState() =>
      _M3ConnectedGroupSectionState();
}

class _M3ConnectedGroupSectionState extends State<M3ConnectedGroupSection> {
  static const List<M3Segment<int>> _views = [
    M3Segment(value: 0, icon: Icons.album, label: 'Player'),
    M3Segment(value: 1, icon: Icons.lyrics, label: 'Lyrics'),
    M3Segment(value: 2, icon: Icons.queue_music, label: 'Queue'),
  ];
  static const List<M3Segment<int>> _modes = [
    M3Segment(value: 0, icon: Icons.shuffle, semanticLabel: 'Shuffle'),
    M3Segment(value: 1, icon: Icons.repeat, semanticLabel: 'Repeat'),
    M3Segment(value: 2, icon: Icons.favorite, semanticLabel: 'Like'),
  ];
  static const List<M3Segment<int>> _filters = [
    M3Segment(value: 0, label: 'Recently added'),
    M3Segment(value: 1, label: 'Downloaded'),
    M3Segment(value: 2, label: 'Most played this year'),
  ];

  Set<int> _view = {0};
  Set<int> _mode = {0};
  Set<int> _filter = {0};
  ValueNotifier<int>? _beat;

  void _onBeat() => setState(() {
        final beat = _beat!.value;
        _view = {beat % 3};
        _mode = {if (beat.isOdd) 0, if (beat % 3 != 0) 2};
        _filter = {beat % 2};
      });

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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: M3Corners.medium);
    void view(Set<int> next) => setState(() => _view = next);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Connected groups', style: text.headlineSmall),
        gap,
        M3ConnectedGroup<int>(
            segments: _views, selected: _view, onChanged: view),
        gap,
        M3ConnectedGroup<int>(
          segments: _modes,
          selected: _mode,
          multiSelect: true,
          height: 56,
          onChanged: (next) => setState(() => _mode = next),
        ),
        gap,
        M3ConnectedGroup<int>(
          segments: _filters,
          selected: _filter,
          onChanged: (next) => setState(() => _filter = next),
        ),
        gap,
        // Too narrow for its labels.
        SizedBox(
          width: 200,
          child: M3ConnectedGroup<int>(
              segments: _views, selected: _view, onChanged: view),
        ),
        gap,
        M3ConnectedGroup<int>(
            segments: _views, selected: _view, onChanged: null),
        gap,
        Directionality(
          textDirection: TextDirection.rtl,
          child: M3ConnectedGroup<int>(
              segments: _views, selected: _view, onChanged: view),
        ),
      ],
    );
  }
}
