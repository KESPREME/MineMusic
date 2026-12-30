import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../screens/song_transitions_screen.dart';
import '../../services/transition/transition_settings.dart';
// Only the words and the order of the choices, so both themes say the same.
import '../../widgets/queue_transition_connector.dart' show describeUpcoming;
import '../../widgets/transition_chip.dart' show TransitionChip;
import '../components/m3_buttons.dart';
import '../components/m3_dialog.dart';
import '../components/m3_empty.dart';
import '../components/m3_snack.dart';
import '../components/m3_track_row.dart';
import '../sheets/m3_song_sheets.dart';
import '../tokens/m3_haptics.dart';
import 'm3_queue_list.dart';
import 'm3_queue_rows.dart';

/// The three lists the queue plays from, in that order.
enum _Section { queue, collection, autoplay }

/// One place in a section. It is the row's identity, so that the same song
/// twice is still two rows.
class _Entry {
  _Entry(this.track);

  Track track;
}

/// Keeps each row the same entry while its section changes around it.
class _Tracker {
  List<_Entry> entries = [];

  List<_Entry> follow(List<Track> tracks) {
    final old = <String, List<_Entry>>{};
    for (final e in entries) {
      (old[e.track.id] ??= []).add(e);
    }
    return entries = [
      for (final track in tracks) _take(old[track.id], track),
    ];
  }

  _Entry _take(List<_Entry>? same, Track track) {
    if (same == null || same.isEmpty) return _Entry(track);
    final i = same.indexWhere((e) => identical(e.track, track));
    return same.removeAt(i < 0 ? 0 : i)..track = track;
  }

  // New lists, never edits: the one on screen is what rows are sprung from.
  void move(int from, int to) {
    final next = [...entries];
    next.insert(to, next.removeAt(from));
    entries = next;
  }

  void drop(_Entry entry) => entries = [
        for (final e in entries)
          if (e != entry) e,
      ];
}

/// Something removed that can still be put back.
class _Removal {
  _Removal(this.track, {this.restore});

  final Track track;

  /// Null for a station song: it is only hidden until its chance to be taken
  /// back has passed, since the station takes nothing in.
  final VoidCallback? restore;
}

/// What plays next. Draws no background, header or playback controls: the
/// player has those.
class M3QueueView extends StatefulWidget {
  const M3QueueView({super.key, this.padding = EdgeInsets.zero});

  /// Kept clear at the ends of the list, such as for the header.
  final EdgeInsets padding;

  @override
  State<M3QueueView> createState() => _M3QueueViewState();
}

class _M3QueueViewState extends State<M3QueueView> {
  final Map<_Section, _Tracker> _trackers = {
    for (final s in _Section.values) s: _Tracker(),
  };

  /// What can be undone, the latest last.
  final List<_Removal> _removals = [];
  int _snack = 0;
  bool _snackOpen = false;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _shown;

  late MusicProvider _music;
  Listenable? _transitions;

  String? _currentId;

  /// The first two rows coming up, to notice the first one being used up.
  _Entry? _head;
  _Entry? _second;
  M3QueueDeparture? _departure;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _music = context.read<MusicProvider>();
    _transitions ??=
        Listenable.merge([_music.upcomingMix, _music.transitionSettings])
          ..addListener(_onTransitions);
  }

  void _onTransitions() => setState(() {});

  @override
  void dispose() {
    _transitions?.removeListener(_onTransitions);
    final music = _music;
    final hidden = _hidden;
    _removals.removeWhere((r) => r.restore == null);
    if (hidden.isNotEmpty) {
      // Not while the tree is being taken down: this notifies listeners.
      scheduleMicrotask(() {
        for (final track in hidden) {
          _dropStation(music, track);
        }
      });
    }
    super.dispose();
  }

  // What the provider holds.

  List<Track> get _hidden => [
        for (final r in _removals)
          if (r.restore == null) r.track,
      ];

  List<Track> _tracks(_Section section) => switch (section) {
        _Section.queue => _music.queue,
        _Section.collection => _music.upcomingCollection,
        _Section.autoplay => _music.autoplayQueue,
      };

  void _reorder(_Section section, int from, int to) {
    // The provider's indices count the place the song leaves.
    final at = to > from ? to + 1 : to;
    switch (section) {
      case _Section.queue:
        _music.reorderQueueItem(from, at);
      case _Section.collection:
        _music.reorderCollectionItem(from, at);
      case _Section.autoplay:
        _music.reorderAutoplayItem(from, at);
    }
  }

  /// Takes a song off the station. Removing by song takes the listener's own
  /// picks of it first, so those are set aside and put back.
  static void _dropStation(MusicProvider music, Track track) {
    final picks = music.queue;
    final same = [
      for (var i = 0; i < picks.length; i++)
        if (picks[i].id == track.id) i,
    ];
    for (final i in same.reversed) {
      music.removeFromQueue(i);
    }
    music.removeFromQueue(track);
    for (final i in same) {
      music.addToQueue(picks[i]);
      music.reorderQueueItem(music.queue.length - 1, i);
    }
  }

  // What the listener does.

  Future<void> _play(Track track) async {
    try {
      await _music.playTrack(track, setContext: false, clearQueue: false);
    } catch (_) {
      if (mounted) _tell('Could not play ${track.trackName}');
    }
  }

  /// Where [entry]'s song is in [tracks] now, which may not be where its row
  /// was drawn. Negative if it has gone.
  int _indexIn(_Section section, List<Track> tracks, _Entry entry) {
    final shown = _trackers[section]!.entries.indexOf(entry);
    if (shown >= 0 &&
        shown < tracks.length &&
        identical(tracks[shown], entry.track)) {
      return shown;
    }
    return tracks.indexWhere((t) => identical(t, entry.track));
  }

  /// Puts [entry] at place [to] of its section, as shown.
  void _move(_Section section, _Entry entry, int to) {
    // Station places are the provider's only with nothing hidden.
    if (section == _Section.autoplay) _commit();
    final tracker = _trackers[section]!;
    final from = tracker.entries.indexOf(entry);
    final tracks = _tracks(section);
    final at = _indexIn(section, tracks, entry);
    if (from >= 0 && at >= 0) {
      final target = (at + to - from).clamp(0, tracks.length - 1);
      if (target != at) {
        tracker.move(from, to.clamp(0, tracker.entries.length - 1));
        _reorder(section, at, target);
      }
    }
    setState(() {});
  }

  void _remove(_Section section, _Entry entry) {
    final tracker = _trackers[section]!;
    final track = entry.track;
    final music = _music;
    switch (section) {
      case _Section.queue:
        final tracks = music.queue;
        final i = _indexIn(section, tracks, entry);
        if (i < 0) return;
        final before = i > 0 ? tracks[i - 1] : null;
        final after = i + 1 < tracks.length ? tracks[i + 1] : null;
        tracker.drop(entry);
        _head = null;
        _removals.add(_Removal(track, restore: () {
          final at = _placeFor(music.queue, i, before, after);
          music.addToQueue(track);
          music.reorderQueueItem(music.queue.length - 1, at);
        }));
        music.removeFromQueue(i);
      case _Section.autoplay:
        tracker.drop(entry);
        _head = null;
        _removals.add(_Removal(track));
      case _Section.collection:
        return;
    }
    setState(() {});
    // With nowhere to offer the undo there is nothing to wait for.
    if (Scaffold.maybeOf(context) == null) {
      _commit();
    } else {
      _offerUndo();
    }
  }

  /// Where a removed song goes back: where it was, going by the songs that
  /// were around it if the queue has moved on. A song can be there twice, so
  /// the neighbour nearest the old place counts.
  static int _placeFor(List<Track> now, int was, Track? before, Track? after) {
    int? nearest(Track? track, int near) {
      int? found;
      for (var i = 0; i < now.length; i++) {
        if (!identical(now[i], track)) continue;
        if (found == null || (i - near).abs() < (found - near).abs()) {
          found = i;
        }
      }
      return found;
    }

    final p = nearest(before, was - 1);
    if (p != null) return p + 1;
    return nearest(after, was) ?? was.clamp(0, now.length);
  }

  void _offerUndo() {
    final turn = ++_snack;
    final shown = _shown = showM3Snack(
      context,
      message: 'Removed ${_removals.last.track.trackName}',
      onUndo: _undo,
    );
    _snackOpen = true;
    shown.closed.then((reason) {
      // A newer one of ours took over.
      if (turn != _snack) return;
      _snackOpen = false;
      if (reason != SnackBarClosedReason.action) _commit();
    });
  }

  /// Takes our own snack away, and never somebody else's.
  void _closeSnack() {
    _snack++;
    if (_snackOpen) _shown?.close();
    _snackOpen = false;
    _shown = null;
  }

  void _undo() {
    if (_removals.isEmpty) return;
    final removal = _removals.removeLast();
    removal.restore?.call();
    if (!mounted) return;
    setState(() {});
    // The one before is offered next. After this one has been dismissed, or
    // the dismissal would take the new one with it.
    if (_removals.isNotEmpty) {
      scheduleMicrotask(() {
        if (mounted && _removals.isNotEmpty) _offerUndo();
      });
    }
  }

  /// The chance to undo is over: hidden station songs leave for good.
  void _commit() {
    if (_removals.isEmpty) return;
    final hidden = _hidden;
    _removals.clear();
    _closeSnack();
    for (final track in hidden) {
      _dropStation(_music, track);
    }
    if (mounted) setState(() {});
  }

  void _playNext(_Section section, _Entry entry) {
    final track = entry.track;
    switch (section) {
      case _Section.queue:
        _move(section, entry, 0);
        return;
      case _Section.autoplay:
        _trackers[section]!.drop(entry);
        _dropStation(_music, track);
      case _Section.collection:
        break;
    }
    _music.playNext(track);
  }

  void _setAutoplay(bool on) {
    final music = _music;
    if (on == music.autoplayEnabled) return;
    M3Haptics.toggle(on);
    // Station songs on their way out go with the rest.
    if (!on && _hidden.isNotEmpty) {
      _removals.removeWhere((r) => r.restore == null);
      _closeSnack();
      if (_removals.isNotEmpty && Scaffold.maybeOf(context) != null) {
        _offerUndo();
      }
    }
    final current = music.currentTrack;
    if (!on && music.queue.isEmpty && current != null) {
      // With nothing queued a toggle only looks for more songs, so give it
      // something queued while it switches off.
      music.addToQueue(current);
      music.toggleAutoplay();
      music.removeFromQueue(music.queue.length - 1);
    } else {
      music.toggleAutoplay();
    }
  }

  Future<void> _confirmClear() async {
    final sure = await showM3Dialog<bool>(
      context: context,
      // The player is drawn above the app's navigator.
      useRootNavigator: false,
      builder: (context) => M3Dialog(
        icon: Icons.playlist_remove_rounded,
        title: 'Clear queue?',
        content:
            const Text('Songs you added and autoplay songs will be removed.'),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          M3Button(
            label: 'Clear',
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    _commit();
    // Cleared, not played: nothing is seen leaving.
    _head = null;
    _music.clearQueue();
    _tell('Queue cleared');
  }

  void _tell(String message) {
    if (Scaffold.maybeOf(context) != null) {
      showM3Snack(context, message: message);
    }
  }

  void _more(Track track) =>
      showM3SongSheet(context, track: track, inQueue: true);

  // Building.

  @override
  Widget build(BuildContext context) {
    final queue = context.select<MusicProvider, List<Track>>((m) => m.queue);
    final collection =
        context.select<MusicProvider, List<Track>>((m) => m.upcomingCollection);
    final station =
        context.select<MusicProvider, List<Track>>((m) => m.autoplayQueue);
    final source =
        context.select<MusicProvider, String>((m) => m.queueSourceLabel);
    final autoplay =
        context.select<MusicProvider, bool>((m) => m.autoplayEnabled);
    final current =
        context.select<MusicProvider, Track?>((m) => m.currentTrack);
    final playing = context.select<MusicProvider, bool>((m) => m.isPlaying);
    final canClear =
        context.select<MusicProvider, bool>((m) => m.canClearQueue);

    // A hidden song the station has dropped by itself has nothing to undo.
    _removals.removeWhere(
        (r) => r.restore == null && !station.any((t) => t.id == r.track.id));
    final hidden = {for (final t in _hidden) t.id};

    final entries = {
      _Section.queue: _trackers[_Section.queue]!.follow(queue),
      _Section.collection: _trackers[_Section.collection]!.follow(collection),
      _Section.autoplay: _trackers[_Section.autoplay]!.follow(autoplay
          ? [
              for (final t in station)
                if (!hidden.contains(t.id)) t,
            ]
          : const []),
    };

    final sizes = M3QueueSizes.of(context);
    _noteDeparture(context, current, entries);

    final clear = canClear ? _confirmClear : null;
    // Beside the first heading of what is coming.
    final first = entries[_Section.queue]!.isNotEmpty
        ? _Section.queue
        : entries[_Section.collection]!.isNotEmpty
            ? _Section.collection
            : _Section.autoplay;
    final songs = entries[_Section.queue]!.isNotEmpty ||
        entries[_Section.collection]!.isNotEmpty;

    List<M3QueueBlock> section(_Section section, String title) {
      final list = entries[section]!;
      if (list.isEmpty) return const [];
      return [
        M3QueueBox(
          'head ${section.name}',
          height: sizes.heading,
          child: M3QueueHeading(title,
              count: list.length, onClear: section == first ? clear : null),
        ),
        _rows(section, list, sizes),
      ];
    }

    final blocks = <M3QueueBlock>[
      if (current != null) ...[
        M3QueueBox(
          'now',
          height: sizes.heading + sizes.row,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: sizes.heading,
                child: const M3QueueHeading('Now playing'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kM3QueueSide),
                child: SizedBox(
                  height: sizes.row,
                  child: M3QueueRow(
                    key: ValueKey(current.id),
                    track: current,
                    current: true,
                    playing: playing,
                    position: M3RowPosition.single,
                    onTap: () => _play(current),
                    onMore: () => _more(current),
                  ),
                ),
              ),
            ],
          ),
        ),
        _transitionLine(context, sizes),
      ],
      ...section(_Section.queue, 'Next in queue'),
      ...section(_Section.collection, 'Next from $source'),
      M3QueueBox(
        'head autoplay',
        height: sizes.autoplay,
        child: M3QueueAutoplay(
          on: autoplay,
          finding: station.isEmpty,
          onChanged: _setAutoplay,
          onClear: first == _Section.autoplay ? clear : null,
        ),
      ),
      if (entries[_Section.autoplay]!.isNotEmpty)
        _rows(_Section.autoplay, entries[_Section.autoplay]!, sizes),
    ];

    return M3QueueList(
      blocks: blocks,
      padding: widget.padding,
      departure: _departure,
      fill: songs || autoplay
          ? null
          : const M3Empty(
              icon: Icons.queue_music_rounded,
              title: 'Queue is empty',
              message: 'Songs you play next will appear here',
            ),
    );
  }

  /// The first row has been played: it is seen leaving. Either its song has
  /// just started, or the queue gave it up before the player said so.
  void _noteDeparture(BuildContext context, Track? current,
      Map<_Section, List<_Entry>> entries) {
    final coming = [for (final s in _Section.values) ...entries[s]!];
    final head = coming.firstOrNull;
    final was = _head;
    final started = current?.id != _currentId && was?.track.id == current?.id;
    final usedUp = head != null && head == _second;
    if (was != null && !coming.contains(was) && (started || usedUp)) {
      _departure = M3QueueDeparture(
        was,
        M3QueueRow(
          track: was.track,
          position: M3RowPosition.single,
          onTap: () {},
        ),
      );
    }
    _currentId = current?.id;
    _head = head;
    _second = coming.elementAtOrNull(1);
  }

  M3QueueRows _rows(
      _Section section, List<_Entry> entries, M3QueueSizes sizes) {
    Widget row(int i, Widget? handle, {M3RowPosition? position}) {
      final entry = entries[i];
      final removable = section != _Section.collection;
      return M3QueueRow(
        track: entry.track,
        position: position,
        dragHandle: handle,
        onTap: () => _play(entry.track),
        onMore: () => _more(entry.track),
        onRemove: removable ? () => _remove(section, entry) : null,
        // Already next.
        onPlayNext: section == _Section.queue && i == 0
            ? null
            : () => _playNext(section, entry),
        onMoveUp: i > 0 ? () => _move(section, entry, i - 1) : null,
        onMoveDown:
            i < entries.length - 1 ? () => _move(section, entry, i + 1) : null,
      );
    }

    return M3QueueRows(
      section,
      keys: entries,
      rowHeight: sizes.row,
      row: (context, i, handle, position) => row(i, handle, position: position),
      lifted: (context, i) => row(
        i,
        const SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Icon(Icons.drag_handle_rounded),
        ),
        position: M3RowPosition.of(i, entries.length),
      ),
      onMove: (from, to) {
        if (from >= entries.length || to >= entries.length) return;
        // The entry in the hand, and the place of the one it lands on.
        _move(section, entries[from], to);
      },
    );
  }

  M3QueueBox _transitionLine(BuildContext context, M3QueueSizes sizes) {
    final music = _music;
    final TransitionSettings settings = music.transitionSettings;
    final upcoming = music.upcomingMix.value;
    final offer = !settings.enabled && settings.loaded && !settings.tipSeen;
    final described = settings.enabled && upcoming != null
        ? describeUpcoming(upcoming, settings)
        : null;
    final detail = offer
        ? 'Crossfade or AutoMix, so one song flows into the next.'
        : described == null
            ? null
            : [described.label, described.detail]
                .nonNulls
                .join('. ')
                .replaceAll('tracks', 'songs');
    return M3QueueBox(
      'transition',
      height: sizes.transition(detail != null),
      child: M3QueueTransition(
        label: TransitionChip.label(settings),
        on: settings.enabled,
        detail: detail,
        onTap: () {
          final next = TransitionChip.next(settings);
          settings.setStyle(next.style);
          settings.setEnabled(next.enabled);
          if (offer) settings.setTipSeen(true);
        },
        onSettings: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SongTransitionsScreen(settings: settings),
        )),
        onDismiss: offer ? () => settings.setTipSeen(true) : null,
      ),
    );
  }
}
