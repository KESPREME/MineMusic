import 'package:flutter/material.dart';

import '../../components/m3_press.dart';
import '../../components/m3_track_row.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Track rows: a group, every state, swipes, long text and RTL.
class TrackRowSection extends StatefulWidget {
  const TrackRowSection({super.key});

  @override
  State<TrackRowSection> createState() => _TrackRowSectionState();
}

class _TrackRowSectionState extends State<TrackRowSection> {
  static const _songs = [
    ('Golden Hour', 'The Daydreamers'),
    ('Paper Planes at Night', 'Mira'),
    ('Low Tide', 'Coast Guard Choir'),
    ('A song whose name goes on and on until it cannot fit', 'Everyone'),
  ];

  final Set<int> _removed = {};
  final Set<int> _selected = {};
  int _current = 1;
  bool _playing = true;
  ValueNotifier<int>? _beat;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  /// The playing song moves down the list and pauses every other time round.
  void _onBeat() => setState(() {
        _current = (_current + 1) % _songs.length;
        _playing = _beat!.value % 3 != 0;
        _removed.clear();
      });

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  Widget _row(int i) {
    final (title, artist) = _songs[i];
    return M3TrackRow(
      key: ValueKey(i),
      title: title,
      subtitle: artist,
      explicit: i == 1 || i == 3,
      current: i == _current,
      playing: _playing,
      selected: _selected.contains(i),
      onTap: () => setState(() {
        if (_selected.isNotEmpty) {
          if (!_selected.remove(i)) _selected.add(i);
        } else if (_current == i) {
          _playing = !_playing;
        } else {
          _current = i;
          _playing = true;
        }
      }),
      onLongPress: () => setState(() {
        if (!_selected.remove(i)) _selected.add(i);
      }),
      trailing: M3Press(
        onTap: () {},
        semanticLabel: 'More',
        builder: (context, pressed, states) =>
            const Icon(Icons.more_vert_rounded),
      ),
      startAction: M3RowAction(
          icon: Icons.queue_music_rounded,
          label: 'Add to queue',
          onCommit: () {}),
      endAction: M3RowAction(
          icon: Icons.delete_outline_rounded,
          label: 'Remove from queue',
          removes: true,
          onCommit: () => setState(() => _removed.add(i))),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(text, style: M3Type.of(context).emphasized.titleMedium),
      );

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title('Track rows'),
          M3RowGroup(children: [
            for (var i = 0; i < _songs.length; i++)
              if (!_removed.contains(i)) _row(i),
          ]),
          _title('Single, selected, not tappable, drag handle'),
          const M3TrackRow(
              title: 'Selected',
              subtitle: 'Long press to pick',
              selected: true),
          const SizedBox(height: 8),
          const M3TrackRow(
            title: 'No tap',
            subtitle: 'Nothing to do',
            dragHandle: Icon(Icons.drag_handle_rounded),
          ),
          _title('Right to left'),
          const Directionality(
            textDirection: TextDirection.rtl,
            child: M3RowGroup(children: [
              M3TrackRow(title: 'أغنية', subtitle: 'فنان', explicit: true),
              M3TrackRow(title: 'أغنية ثانية', current: true),
            ]),
          ),
        ],
      );
}
