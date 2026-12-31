import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/share_text.dart';
import '../../../widgets/artist_picker_sheet.dart' show ArtistPickerSheet;
import '../../../widgets/collection_play_disc.dart' show CollectionPlay;
import '../../../widgets/download_message.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../sheets/m3_artist_sheet.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../m3_art.dart';
import 'm3_library_parts.dart';

/// The picture at the head of the menu.
Widget m3MenuCover(String url, {IconData icon = Icons.album_rounded}) =>
    ClipRRect(
      borderRadius: BorderRadius.circular(M3Corners.medium),
      child: M3Art(url, icon: icon),
    );

/// What an added row of the sheet gets to work with.
typedef M3CollectionCall = ({
  /// Outlives the sheet, which has closed by now. For a row that opens over
  /// the sheet, the sheet itself.
  BuildContext host,
  MusicProvider music,
  List<Track> tracks,
});

class M3CollectionRow {
  const M3CollectionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.needsTracks = false,
  }) : over = null;

  /// Opens something over the menu, which waits. [over] answers true once the
  /// job is done, and the menu closes too.
  const M3CollectionRow.over({
    required this.icon,
    required this.label,
    required Future<bool> Function(M3CollectionCall call) this.over,
  })  : onTap = null,
        danger = false,
        needsTracks = false;

  final IconData icon;
  final String label;
  final bool danger;

  /// Waits for the songs first.
  final bool needsTracks;
  final Future<void> Function(M3CollectionCall call)? onTap;
  final Future<bool> Function(M3CollectionCall call)? over;
}

/// The menu of an album or playlist: the same actions as the glass one, with
/// the songs fetched once, when it opens.
Future<void> showM3CollectionSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required Future<List<Track>> Function() loadTracks,
  String collectionId = '',
  String? artistName,
  Widget? cover,
  CollectionPlay? play,
  List<M3CollectionRow> extraRows = const [],
  List<M3CollectionRow> dangerRows = const [],
  String? emptyMessage,
}) {
  final music = context.read<MusicProvider>();
  final host = Navigator.of(context).context;
  return openM3Sheet<void>(
    context,
    label: title,
    initialFraction: .7,
    builder: (sheet, scroll) => _Body(
      scroll: scroll,
      host: host,
      music: music,
      title: title,
      subtitle: subtitle,
      loadTracks: loadTracks,
      collectionId: collectionId,
      artistName: artistName,
      cover: cover,
      play: play,
      extraRows: extraRows,
      dangerRows: dangerRows,
      emptyMessage: emptyMessage,
    ),
  );
}

class _Body extends StatefulWidget {
  const _Body({
    required this.scroll,
    required this.host,
    required this.music,
    required this.title,
    required this.subtitle,
    required this.loadTracks,
    required this.collectionId,
    required this.artistName,
    required this.cover,
    required this.play,
    required this.extraRows,
    required this.dangerRows,
    required this.emptyMessage,
  });

  final ScrollController scroll;
  final BuildContext host;
  final MusicProvider music;
  final String title;
  final String subtitle;
  final Future<List<Track>> Function() loadTracks;
  final String collectionId;
  final String? artistName;
  final Widget? cover;
  final CollectionPlay? play;
  final List<M3CollectionRow> extraRows;
  final List<M3CollectionRow> dangerRows;
  final String? emptyMessage;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  late Future<List<Track>> _tracks = widget.loadTracks();
  bool _loaded = false;
  bool _failed = false;
  String? _waiting;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() {
    _tracks.then((t) {
      if (mounted) {
        setState(() {
          _loaded = t.isNotEmpty;
          _failed = t.isEmpty;
        });
      }
    }, onError: (_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  /// Closes the sheet and runs [action] with the songs once they are in. With
  /// [stays] the sheet waits for it instead.
  Future<void> _withTracks(
      String key, Future<void> Function(List<Track>) action,
      {bool stays = false}) async {
    if (_waiting != null) return;
    if (_failed) {
      // The failure may have been a dropped connection.
      setState(() {
        _failed = false;
        _tracks = widget.loadTracks();
      });
      _watch();
    }
    if (!_loaded) setState(() => _waiting = key);
    var tracks = const <Track>[];
    try {
      tracks = await _tracks;
    } catch (_) {}
    if (!mounted) return;
    if (tracks.isEmpty) {
      setState(() {
        _waiting = null;
        _failed = true;
      });
      return;
    }
    // The songs may have taken a while, and something else may be up by now.
    final front = ModalRoute.of(context)?.isCurrent ?? false;
    if (!stays && front) {
      Navigator.of(context).pop();
    } else {
      setState(() => _waiting = null);
      // What opens over this sheet waits for it to be in front.
      if (stays && !front) return;
    }
    await action(tracks);
  }

  void _close() {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  void _tell(String message) {
    if (widget.host.mounted) m3Teller(widget.host)(message);
  }

  Future<void> _play(List<Track> tracks, {bool shuffle = false}) async {
    final list = shuffle ? (List<Track>.of(tracks)..shuffle()) : tracks;
    final custom = widget.play;
    if (custom != null) return custom(widget.music, list);
    await widget.music.playTrackList(list,
        initialIndex: 0,
        playlistId: MusicProvider.contextNamed(widget.title));
  }

  Future<void> _playNext(List<Track> tracks) async {
    // Each goes to the front, so the last goes first.
    for (final t in tracks.reversed) {
      widget.music.playNext(t);
    }
    _tell('Playing next: ${m3Count(tracks.length)}');
  }

  Future<void> _queue(List<Track> tracks) async {
    widget.music.addListToQueue(tracks);
    _tell('Added ${m3Count(tracks.length)} to the queue');
  }

  Future<void> _download(List<Track> tracks) async {
    final todo = widget.music.notYetDownloaded(tracks);
    _tell(downloadMessage(tracks, todo));
    if (todo.isNotEmpty) await widget.music.downloadTracks(todo);
  }

  Future<void> _add(List<Track> tracks) async {
    if (await showM3AddToPlaylistSheet(context, tracks)) _close();
  }

  Widget _row(String key, IconData icon, String label, VoidCallback onTap,
          {bool danger = false}) =>
      M3SheetRow(
        key: ValueKey(key),
        icon: icon,
        label: label,
        danger: danger,
        trailing: _waiting == key
            ? const M3LoadingIndicator(size: 32, semanticLabel: 'Loading songs')
            : null,
        onTap: onTap,
      );

  Widget _added(M3CollectionRow row) {
    if (row.over case final over?) {
      return _row(row.label, row.icon, row.label, () async {
        final done = await over(
            (host: context, music: widget.music, tracks: const []));
        if (done) _close();
      });
    }
    Future<void> run(List<Track> tracks) => row.onTap!(
        (host: widget.host, music: widget.music, tracks: tracks));
    return _row(
      row.label,
      row.icon,
      row.label,
      row.needsTracks
          ? () => _withTracks(row.label, run)
          : () {
              Navigator.of(context).pop();
              unawaited(run(const []));
            },
      danger: row.danger,
    );
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.artistName ?? '';
    final link = collectionShareLink(widget.collectionId) != null;
    return ListView(
      controller: widget.scroll,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, right: 8),
          child: M3SheetHeading(
            widget.title,
            subtitle: _failed
                ? widget.emptyMessage ?? 'Could not load the songs. Try again.'
                : widget.subtitle,
            trailing: widget.cover == null
                ? null
                : SizedBox.square(dimension: 56, child: widget.cover),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: M3Button(
                  label: _waiting == 'play' ? 'Loading' : 'Play',
                  icon: Icons.play_arrow_rounded,
                  size: M3ButtonSize.medium,
                  onPressed: () => _withTracks('play', _play),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: M3Button(
                  label: _waiting == 'shuffle' ? 'Loading' : 'Shuffle',
                  icon: Icons.shuffle_rounded,
                  size: M3ButtonSize.medium,
                  variant: M3ButtonVariant.tonal,
                  onPressed: () => _withTracks(
                      'shuffle', (t) => _play(t, shuffle: true)),
                ),
              ),
            ],
          ),
        ),
        M3SheetGroup(children: [
          _row('next', Icons.queue_play_next_rounded, 'Play next',
              () => _withTracks('next', _playNext)),
          _row('queue', Icons.queue_music_rounded, 'Add to queue',
              () => _withTracks('queue', _queue)),
          _row('add', Icons.playlist_add_rounded, 'Add to a playlist',
              () => _withTracks('add', _add, stays: true)),
          _row('download', Icons.download_rounded, 'Download',
              () => _withTracks('download', _download)),
          for (final row in widget.extraRows) _added(row),
          if (artist.isNotEmpty)
            _row('artist', Icons.person_rounded, 'Go to artist', () {
              final navigator = Navigator.of(context);
              final several =
                  ArtistPickerSheet.parseArtists(artist).length > 1;
              if (!several) navigator.pop();
              openM3ArtistOrPicker(several ? context : widget.host, artist,
                  onLeaving: several ? navigator.pop : null);
            }),
          if (link)
            _row('share', Icons.share_rounded, 'Share', () {
              Navigator.of(context).pop();
              SharePlus.instance.share(ShareParams(
                  text: collectionShareText(
                      title: widget.title,
                      artist: widget.artistName,
                      id: widget.collectionId)));
            }),
        ]),
        if (widget.dangerRows.isNotEmpty)
          M3SheetGroup(
              children: [for (final row in widget.dangerRows) _added(row)]),
      ],
    );
  }
}
