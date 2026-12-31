import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/playlist.dart';
import '../../models/track.dart';
import '../../presentation/playlists/playlist_query.dart';
import '../../providers/music_provider.dart';
import '../../widgets/playlist/playlist_cover.dart';
import '../components/m3_buttons.dart';
import '../components/m3_dialog.dart';
import '../components/m3_search_field.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_type.dart';
import 'm3_sheet_parts.dart';

/// Puts [tracks] in any number of playlists, or in a new one. True once done,
/// false if it was closed without.
Future<bool> openM3AddToPlaylist(
    BuildContext context, List<Track> tracks) async {
  if (tracks.isEmpty) return false;
  final tell = m3Teller(context);
  final message = await openM3Sheet<String>(
    context,
    label: 'Add to playlist',
    builder: (_, controller) => _AddToPlaylist(tracks, controller),
  );
  if (message != null) tell(message);
  return message != null;
}

class _AddToPlaylist extends StatefulWidget {
  const _AddToPlaylist(this.tracks, this.controller);

  final List<Track> tracks;
  final ScrollController controller;

  @override
  State<_AddToPlaylist> createState() => _AddToPlaylistState();
}

class _AddToPlaylistState extends State<_AddToPlaylist> {
  /// From this many playlists on, they can be searched.
  static const _searchFrom = 6;

  final Set<String> _picked = {};
  final TextEditingController _search = TextEditingController();
  bool _busy = false;

  List<Track> get _tracks => widget.tracks;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// How many of the songs [playlist] has already.
  int _have(Playlist playlist) {
    final ids = playlist.tracks.map((t) => t.id).toSet();
    return _tracks.where((t) => ids.contains(t.id)).length;
  }

  Future<void> _add(List<Playlist> all) async {
    if (_picked.isEmpty || _busy) return;
    setState(() => _busy = true);
    final music = context.read<MusicProvider>();
    final names = <String>[];
    var added = 0;
    for (final id in _picked) {
      final playlist = all.where((p) => p.id == id).firstOrNull;
      if (playlist == null) continue;
      final count = await music.addTracksToPlaylist(id, _tracks);
      if (count > 0) {
        added += count;
        names.add(playlist.name);
      }
    }
    M3Haptics.commit();
    if (!mounted) return;
    Navigator.of(context).pop(added == 0
        ? 'Already in ${_picked.length == 1 ? 'that playlist' : 'those playlists'}'
        : names.length == 1
            ? 'Added to ${names.first}'
            : 'Added to ${names.length} playlists');
  }

  Future<void> _create() async {
    final made = await openM3Dialog<({String name, String about})>(
      context,
      builder: (_) => const _NewPlaylist(),
    );
    if (made == null || !mounted) return;
    final music = context.read<MusicProvider>();
    final playlist = await music.createPlaylistWith(
        name: made.name, tracks: _tracks, description: made.about);
    if (playlist == null || !mounted) return;
    final songs =
        _tracks.length == 1 ? '' : ' with ${_tracks.length} songs';
    Navigator.of(context).pop('Created "${playlist.name}"$songs');
  }

  @override
  Widget build(BuildContext context) {
    // The list itself changes, such as when one is made.
    final music = context.watch<MusicProvider>();
    final all =
        sortPlaylists(music.userPlaylists, PlaylistSort.recentlyUpdated);
    final query = normalizeName(_search.text);
    final shown = query.isEmpty
        ? all
        : all.where((p) => normalizeName(p.name).contains(query)).toList();
    final scheme = Theme.of(context).colorScheme;
    final quiet = M3Type.of(context)
        .baseline
        .bodyMedium!
        .copyWith(color: scheme.onSurfaceVariant);
    final label = _picked.isEmpty
        ? 'Choose playlists'
        : _picked.length == 1
            ? 'Add to ${all.where((p) => p.id == _picked.first).firstOrNull?.name ?? 'playlist'}'
            : 'Add to ${_picked.length} playlists';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        M3SheetHeading(
          'Add to playlist',
          subtitle: _tracks.length == 1
              ? _tracks.first.trackName
              : '${_tracks.length} songs',
        ),
        if (all.length >= _searchFrom)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: M3SearchField(
              controller: _search,
              hint: 'Find a playlist',
              onChanged: (_) => setState(() {}),
            ),
          ),
        Flexible(
          child: M3SheetScroll(
            controller: widget.controller,
            children: [
              M3SheetGroup(children: [
                M3SheetRow(
                  icon: Icons.add_rounded,
                  label: 'New playlist',
                  onTap: _create,
                ),
                for (final playlist in shown) _row(playlist),
              ]),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: Text(
                      'You have no playlists yet. Make the first one.',
                      style: quiet),
                )
              else if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: Text('No playlists match "${_search.text.trim()}"',
                      style: quiet),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: M3Button(
              label: label,
              icon: Icons.playlist_add_check_rounded,
              onPressed: _picked.isEmpty || _busy ? null : () => _add(all),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(Playlist playlist) {
    final have = _have(playlist);
    final complete = have == _tracks.length;
    final count = playlist.tracks.length;
    final songs = count == 1 ? '1 song' : '$count songs';
    final picked = _picked.contains(playlist.id);
    return M3SheetRow(
      key: ValueKey(playlist.id),
      leading: ExcludeSemantics(
        child: PlaylistCover(
            playlist: playlist, size: 48, radius: M3Corners.medium),
      ),
      label: playlist.name,
      subtitle: complete
          ? (_tracks.length == 1
              ? 'Already in this playlist'
              : 'All already in this playlist')
          : have > 0
              ? '$have already in · $songs'
              : songs,
      dimmed: complete,
      selected: complete || picked,
      trailing: Icon(complete || picked
          ? Icons.check_circle_rounded
          : Icons.radio_button_unchecked_rounded),
      onTap: complete
          ? null
          : () {
              M3Haptics.step();
              setState(() => picked
                  ? _picked.remove(playlist.id)
                  : _picked.add(playlist.id));
            },
    );
  }
}

/// Asks for the name of a new playlist.
class _NewPlaylist extends StatefulWidget {
  const _NewPlaylist();

  @override
  State<_NewPlaylist> createState() => _NewPlaylistState();
}

class _NewPlaylistState extends State<_NewPlaylist> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _about = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  bool get _ready => _name.text.trim().isNotEmpty;

  void _create() {
    if (!_ready) return;
    Navigator.of(context)
        .pop((name: _name.text.trim(), about: _about.text.trim()));
  }

  @override
  Widget build(BuildContext context) => M3Dialog(
        title: 'New playlist',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: 'Name'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _create(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _about,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
          ],
        ),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(),
          ),
          M3Button(label: 'Create', onPressed: _ready ? _create : null),
        ],
      );
}
