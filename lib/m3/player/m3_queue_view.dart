import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/navigation/root_navigator.dart';
import '../pages/more/m3_route.dart';
import '../pages/more/m3_transitions_page.dart';
import '../../models/track.dart';
import '../../presentation/playlists/queue_playlist.dart';
import '../../providers/music_provider.dart';
import '../../services/transition/transition_settings.dart';
// Only the words and the order of the choices, so both themes say the same.
import '../../widgets/queue_transition_connector.dart' show describeUpcoming;
import '../../widgets/transition_chip.dart' show TransitionChip;
import '../components/m3_buttons.dart';
import '../components/m3_dialog.dart';
import '../components/m3_empty.dart';
import '../components/m3_snack.dart';
import '../components/m3_track_row.dart';
import '../pages/detail/m3_own_playlist_page.dart';
import '../pages/detail/m3_playlist_sheets.dart';
import '../sheets/m3_sheet_parts.dart';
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
  _Removal(this.track, this.restore);

  final Track track;
  final VoidCallback restore;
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

  /// The name is being asked for: a second tap asks nothing.
  bool _saving = false;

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
    super.dispose();
  }

  // What the provider holds.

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

  // What the listener does.

  Future<void> _play(Track track) async {
    try {
      await _music.playQueued(track);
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
    final i = _indexIn(section, _tracks(section), entry);
    if (i < 0) return;
    _trackers[section]!.drop(entry);
    _head = null;
    final restore = _take(section, i);
    if (restore == null) return;
    _removals.add(_Removal(entry.track, restore));
    setState(() {});
    // With nowhere to offer the undo there is nothing to wait for.
    if (Scaffold.maybeOf(context) == null) {
      _commit();
    } else {
      _offerUndo();
    }
  }

  /// Takes [section]'s song at [i] out; what is returned puts it back.
  VoidCallback? _take(_Section section, int i) => switch (section) {
        _Section.queue => _music.removeQueueItem(i),
        _Section.collection => _music.removeCollectionItem(i),
        _Section.autoplay => _music.removeStationItem(i),
      };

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
    removal.restore();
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

  /// The chance to undo is over.
  void _commit() {
    if (_removals.isEmpty) return;
    _removals.clear();
    _closeSnack();
    if (mounted) setState(() {});
  }

  void _playNext(_Section section, _Entry entry) {
    final track = entry.track;
    switch (section) {
      case _Section.queue:
        _move(section, entry, 0);
        return;
      case _Section.autoplay:
        final i = _indexIn(section, _tracks(section), entry);
        _trackers[section]!.drop(entry);
        if (i >= 0) _music.removeStationItem(i);
      case _Section.collection:
        break;
    }
    _music.playNext(track);
  }

  void _setAutoplay(bool on) {
    if (on == _music.autoplayEnabled) return;
    M3Haptics.toggle(on);
    unawaited(_music.setAutoplayEnabled(on));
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

  Future<void> _saveQueue() async {
    if (_saving) return;
    _saving = true;
    final music = _music;
    try {
      final made = await showM3PlaylistEditSheet(
        context,
        initialTracks: queuePlaylistTracks(music),
        initialName: queuePlaylistName(music, DateTime.now()),
      );
      if (made == null || !mounted || Scaffold.maybeOf(context) == null) {
        return;
      }
      final count = made.tracks.length;
      showM3Snack(
        context,
        message: 'Playlist saved · $count ${count == 1 ? 'song' : 'songs'}',
        undoLabel: 'Open',
        onUndo: () => _openPlaylist(music, made.id),
      );
    } finally {
      _saving = false;
    }
  }

  /// Down with the player, and the new playlist on the shell's pages.
  static void _openPlaylist(MusicProvider music, String id) {
    music.setHideMiniPlayer(false);
    music.setPlayerExpanded(false);
    music.playerNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    mainNavigatorKey.currentState?.push(MaterialPageRoute<void>(
        builder: (_) => M3OwnPlaylistPage(playlistId: id)));
  }

  void _tell(String message) {
    if (Scaffold.maybeOf(context) != null) {
      showM3Snack(context, message: message);
    }
  }

  void _more(_Section section, _Entry entry) => showM3SongSheet(
        context,
        track: entry.track,
        inQueue: true,
        // This row, and not the same song elsewhere in the queue.
        onRemoveFromQueue: () {
          if (mounted) _remove(section, entry);
        },
      );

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
    final canClear =
        context.select<MusicProvider, bool>((m) => m.canClearQueue);

    final entries = {
      _Section.queue: _trackers[_Section.queue]!.follow(queue),
      _Section.collection: _trackers[_Section.collection]!.follow(collection),
      _Section.autoplay:
          _trackers[_Section.autoplay]!.follow(autoplay ? station : const []),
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
      // The song itself is in the header over the list.
      if (current != null)
        _transitionLine(context, sizes, save: songs ? _saveQueue : null),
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
      return M3QueueRow(
        track: entry.track,
        position: position,
        dragHandle: handle,
        onTap: () => _play(entry.track),
        onMore: () => _more(section, entry),
        onRemove: () => _remove(section, entry),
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

  /// What the chip has no room to say, and the way to the settings.
  void _transitionDetails(
          TransitionSettings settings, String label, String detail) =>
      openM3Sheet<void>(
        context,
        label: 'Transition details',
        builder: (sheet, controller) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            M3SheetHeading(label),
            Flexible(
              child: M3SheetScroll(
                controller: controller,
                children: [
                  M3SheetGroup(children: [
                    M3SheetRow(label: detail),
                    M3SheetRow(
                      icon: Icons.tune_rounded,
                      label: 'Transition settings',
                      onTap: () {
                        Navigator.of(sheet).pop();
                        _openSettings(settings);
                      },
                    ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      );

  void _openSettings(TransitionSettings settings) => m3Push<void>(
      context, M3TransitionsPage(settings: settings));

  M3QueueBox _transitionLine(BuildContext context, M3QueueSizes sizes,
      {VoidCallback? save}) {
    final music = _music;
    final TransitionSettings settings = music.transitionSettings;
    final upcoming = music.upcomingMix.value;
    final offer = !settings.enabled && settings.loaded && !settings.tipSeen;
    final described = settings.enabled && upcoming != null
        ? describeUpcoming(upcoming, settings)
        : null;
    final label = described?.label ?? TransitionChip.label(settings);
    final detail = described?.detail?.replaceAll('tracks', 'songs');
    return M3QueueBox(
      'transition',
      height: sizes.transition(offer: offer),
      child: M3QueueTransition(
        label: label,
        on: settings.enabled,
        offer: offer ? 'Let one song flow into the next.' : null,
        onDetails: detail == null
            ? null
            : () => _transitionDetails(settings, label, detail),
        onTap: () {
          final next = TransitionChip.next(settings);
          settings.setStyle(next.style);
          settings.setEnabled(next.enabled);
          if (offer) settings.setTipSeen(true);
        },
        onSettings: () => _openSettings(settings),
        onDismiss: offer ? () => settings.setTipSeen(true) : null,
        onSave: save,
      ),
    );
  }
}
