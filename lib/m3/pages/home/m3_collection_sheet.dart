import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/share_text.dart';
import '../../../widgets/download_message.dart';
import '../../../widgets/playlist/playlist_edit_sheet.dart';
import '../../../widgets/playlist/playlist_options_sheet.dart'
    show playUserPlaylist, playlistSongsText;
import '../../components/m3_loading_indicator.dart';
import '../../sheets/m3_artist_sheet.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../sheets/m3_song_sheets.dart';
import 'm3_cards.dart';

/// Fetches the songs and starts them; says so when there are none.
Future<void> m3PlayCollection(
  BuildContext context, {
  required String title,
  required Future<List<Track>> Function() load,
  Future<void> Function(MusicProvider music, List<Track> tracks)? play,
  String? emptyMessage,
}) async {
  final music = context.read<MusicProvider>();
  final tell = m3Teller(context);
  List<Track> tracks;
  try {
    tracks = await load();
  } catch (_) {
    tracks = const [];
  }
  if (tracks.isEmpty) {
    tell(emptyMessage ?? 'Couldn\'t load "$title"');
    return;
  }
  if (play != null) {
    await play(music, tracks);
  } else {
    await music.playTrackList(tracks, initialIndex: 0);
  }
}

/// What can be done with an album or playlist. [extra] rows are added below.
Future<void> showM3CollectionSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required String artworkUrl,
  required String collectionId,
  required Future<List<Track>> Function() load,
  String? artistName,
  Future<void> Function(MusicProvider music, List<Track> tracks)? play,
  List<M3SheetRow> Function(BuildContext sheet, BuildContext host)? extra,
  String? emptyMessage,
}) {
  // The navigator outlives the sheet; what follows goes through it.
  final host = Navigator.of(context).context;
  return openM3Sheet<void>(
    context,
    label: 'Options for $title',
    builder: (_, controller) => _CollectionMenu(
      host: host,
      controller: controller,
      title: title,
      subtitle: subtitle,
      artworkUrl: artworkUrl,
      collectionId: collectionId,
      load: load,
      artistName: artistName,
      play: play,
      extra: extra,
      emptyMessage: emptyMessage,
    ),
  );
}

/// The sheet of one of the listener's own playlists.
Future<void> showM3PlaylistSheet(BuildContext context, Playlist playlist) {
  final music = context.read<MusicProvider>();
  return showM3CollectionSheet(
    context,
    title: playlist.name,
    subtitle: 'Playlist, ${playlistSongsText(playlist)}',
    artworkUrl: playlist.imageUrl,
    // A playlist of yours has no public link.
    collectionId: '',
    emptyMessage: 'This playlist is empty. Add songs to it first.',
    load: () async => List<Track>.of(
        music.playlistById(playlist.id)?.tracks ?? playlist.tracks),
    play: (mp, tracks) => playUserPlaylist(mp, playlist, tracks),
    extra: (sheet, host) => [
      M3SheetRow(
        icon: playlist.pinned
            ? Icons.push_pin_outlined
            : Icons.push_pin_rounded,
        label: playlist.pinned ? 'Unpin' : 'Pin to top',
        onTap: () {
          Navigator.of(sheet).pop();
          music.setPlaylistPinned(playlist.id, !playlist.pinned);
        },
      ),
      M3SheetRow(
        icon: Icons.edit_rounded,
        label: 'Edit details',
        onTap: () {
          Navigator.of(sheet).pop();
          if (!host.mounted) return;
          showPlaylistEditSheet(host,
              existing: music.playlistById(playlist.id) ?? playlist);
        },
      ),
      M3SheetRow(
        icon: Icons.delete_outline_rounded,
        label: 'Delete playlist',
        danger: true,
        onTap: () {
          final tell = m3Teller(sheet);
          Navigator.of(sheet).pop();
          final removed = music.deletePlaylistWithUndo(playlist.id);
          if (removed == null) return;
          tell('Deleted "${playlist.name}"',
              onUndo: () => music.restorePlaylist(removed));
        },
      ),
    ],
  );
}

class _CollectionMenu extends StatefulWidget {
  const _CollectionMenu({
    required this.host,
    required this.controller,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.collectionId,
    required this.load,
    this.artistName,
    this.play,
    this.extra,
    this.emptyMessage,
  });

  final BuildContext host;
  final ScrollController controller;
  final String title;
  final String subtitle;
  final String artworkUrl;
  final String collectionId;
  final Future<List<Track>> Function() load;
  final String? artistName;
  final Future<void> Function(MusicProvider, List<Track>)? play;
  final List<M3SheetRow> Function(BuildContext, BuildContext)? extra;
  final String? emptyMessage;

  @override
  State<_CollectionMenu> createState() => _CollectionMenuState();
}

class _CollectionMenuState extends State<_CollectionMenu> {
  // Fetched once, as the sheet opens, so a tap rarely has to wait.
  late Future<List<Track>> _tracks = _fetch();
  bool _failed = false;
  String? _waiting;

  Future<List<Track>> _fetch() async {
    List<Track> tracks;
    try {
      tracks = await widget.load();
    } catch (_) {
      tracks = const [];
    }
    if (mounted && tracks.isEmpty) setState(() => _failed = true);
    return tracks;
  }

  /// Runs [action] with the songs, after the sheet has gone.
  Future<void> _with(
      String key, Future<void> Function(List<Track>) action) async {
    if (_waiting != null) return;
    setState(() {
      _waiting = key;
      // The failure may have been a dropped connection.
      if (_failed) {
        _failed = false;
        _tracks = _fetch();
      }
    });
    final tracks = await _tracks;
    if (!mounted) return;
    if (tracks.isEmpty) {
      setState(() => _waiting = null);
      return;
    }
    Navigator.of(context).pop();
    await action(tracks);
  }

  M3SheetRow _row(
          IconData icon, String label, Future<void> Function(List<Track>) run) =>
      M3SheetRow(
        icon: icon,
        label: label,
        trailing: _waiting == label
            ? const M3LoadingIndicator(size: 24, semanticLabel: 'Loading')
            : null,
        onTap: () => _with(label, run),
      );

  Future<void> _play(List<Track> tracks, {bool shuffle = false}) async {
    final music = widget.host.read<MusicProvider>();
    final list = shuffle ? (List<Track>.of(tracks)..shuffle()) : tracks;
    final custom = widget.play;
    if (custom != null) {
      await custom(music, list);
    } else {
      await music.playTrackList(list, initialIndex: 0);
    }
  }

  static String _songs(int n) => '$n ${n == 1 ? 'song' : 'songs'}';

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    final host = widget.host;
    final artist = widget.artistName ?? '';
    final tell = m3Teller(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        M3SheetHeading(
          widget.title,
          subtitle: _failed
              ? widget.emptyMessage ??
                  "Couldn't load the songs. Tap an option to try again."
              : widget.subtitle,
          trailing: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox.square(
                dimension: 56,
                child: M3Art(widget.artworkUrl,
                    icon: Icons.album_rounded, width: 168)),
          ),
        ),
        Flexible(
          child: M3SheetScroll(
            controller: widget.controller,
            children: [
              M3SheetGroup(children: [
                _row(Icons.play_arrow_rounded, 'Play', _play),
                _row(Icons.shuffle_rounded, 'Shuffle',
                    (t) => _play(t, shuffle: true)),
              ]),
              M3SheetGroup(children: [
                _row(Icons.playlist_play_rounded, 'Play next', (tracks) async {
                  // Each goes to the front, so back to front keeps the order.
                  for (final t in tracks.reversed) {
                    music.playNext(t);
                  }
                  tell('Playing next: ${_songs(tracks.length)}');
                }),
                _row(Icons.queue_music_rounded, 'Add to queue', (tracks) async {
                  music.addListToQueue(tracks);
                  tell('Added ${_songs(tracks.length)} to the queue');
                }),
                _row(Icons.playlist_add_rounded, 'Add to a playlist',
                    (tracks) async {
                  if (host.mounted) {
                    await showM3AddToPlaylistSheet(host, tracks);
                  }
                }),
                _row(Icons.download_rounded, 'Download', (tracks) async {
                  final todo = music.notYetDownloaded(tracks);
                  tell(downloadMessage(tracks, todo));
                  if (todo.isNotEmpty) await music.downloadTracks(todo);
                }),
                if (widget.collectionId.isNotEmpty)
                  M3SheetRow(
                    icon: Icons.share_rounded,
                    label: 'Share',
                    onTap: () {
                      Navigator.of(context).pop();
                      SharePlus.instance.share(ShareParams(
                        text: collectionShareText(
                            title: widget.title,
                            artist: widget.artistName,
                            id: widget.collectionId),
                      ));
                    },
                  ),
                if (artist.isNotEmpty)
                  M3SheetRow(
                    icon: Icons.person_rounded,
                    label: 'Go to artist',
                    onTap: () {
                      Navigator.of(context).pop();
                      if (host.mounted) openM3ArtistOrPicker(host, artist);
                    },
                  ),
              ]),
              if (widget.extra case final extra?)
                M3SheetGroup(children: extra(context, host)),
            ],
          ),
        ),
      ],
    );
  }
}
