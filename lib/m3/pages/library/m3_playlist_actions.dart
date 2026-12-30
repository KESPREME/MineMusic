import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../services/innertube/library_playlists_parser.dart';
import '../../../widgets/download_message.dart';
import '../../../widgets/playlist/playlist_cover.dart';
import '../../../widgets/playlist/playlist_cover_store.dart';
import '../../../widgets/playlist/playlist_options_sheet.dart'
    show playUserPlaylist, playlistSongsText;
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../../presentation/home/home_collections.dart'
    show loadCollectionTracks;
import '../../components/m3_buttons.dart';
import '../../components/m3_press.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import 'm3_collection_sheet.dart';
import 'm3_library_parts.dart';

/// The page of one of the listener's playlists, as it is now.
Widget m3PlaylistPage(Playlist p) => ThemedPlaylistDetailScreen(
      playlistId: p.id,
      playlistName: p.name,
      playlistImage: p.imageUrl,
      cachedTracks: p.tracks,
    );

Widget m3YouTubePlaylistPage(YouTubeLibraryPlaylist y) =>
    ThemedPlaylistDetailScreen(
      playlistId: y.browseId,
      playlistName: y.title,
      playlistImage: y.thumbnailUrl.isEmpty ? null : y.thumbnailUrl,
    );

/// A playlist's picture, filling its square.
Widget m3PlaylistArt(Playlist p) => LayoutBuilder(
      builder: (context, box) => PlaylistCover(
          playlist: p,
          size: box.hasBoundedWidth ? box.biggest.shortestSide : 48,
          radius: 0),
    );

void m3DeletePlaylist(BuildContext context, Playlist p) {
  final music = context.read<MusicProvider>();
  final removed = music.deletePlaylistWithUndo(p.id);
  if (removed == null) return;
  m3Teller(context)('Deleted ${p.name}',
      onUndo: () => music.restorePlaylist(removed));
}

/// The menu of one of the listener's playlists.
Future<void> showM3PlaylistMenu(BuildContext context, Playlist playlist) {
  final music = context.read<MusicProvider>();
  List<Track> current() => List<Track>.of(
      music.playlistById(playlist.id)?.tracks ?? playlist.tracks);
  return showM3CollectionSheet(
    context,
    title: playlist.name,
    subtitle: 'Playlist, ${playlistSongsText(playlist)}',
    cover: ClipRRect(
      borderRadius: BorderRadius.circular(M3Corners.medium),
      child: m3PlaylistArt(playlist),
    ),
    emptyMessage: 'This playlist is empty. Add songs to it first.',
    loadTracks: () async => current(),
    play: (mp, tracks) => playUserPlaylist(mp, playlist, tracks),
    extraRows: [
      M3CollectionRow(
        icon: playlist.pinned
            ? Icons.push_pin_outlined
            : Icons.push_pin_rounded,
        label: playlist.pinned ? 'Unpin' : 'Pin to top',
        onTap: (c) async =>
            c.music.setPlaylistPinned(playlist.id, !playlist.pinned),
      ),
      M3CollectionRow(
        icon: Icons.edit_rounded,
        label: 'Edit details',
        onTap: (c) async {
          final live = c.music.playlistById(playlist.id);
          if (live != null && c.host.mounted) {
            await showM3PlaylistEditor(c.host, existing: live);
          }
        },
      ),
    ],
    dangerRows: [
      M3CollectionRow(
        icon: Icons.delete_outline_rounded,
        label: 'Delete playlist',
        danger: true,
        onTap: (c) async {
          if (c.host.mounted) m3DeletePlaylist(c.host, playlist);
        },
      ),
    ],
  );
}

/// The menu of a playlist from the signed-in YouTube Music account.
Future<void> showM3YouTubeMenu(
    BuildContext context, YouTubeLibraryPlaylist y) {
  final music = context.read<MusicProvider>();
  return showM3CollectionSheet(
    context,
    title: y.title,
    subtitle: 'Playlist from YouTube Music',
    collectionId: y.browseId,
    cover: ClipRRect(
      borderRadius: BorderRadius.circular(M3Corners.medium),
      child: M3Art(y.thumbnailUrl, icon: Icons.queue_music_rounded),
    ),
    loadTracks: () => loadCollectionTracks(music, y.browseId),
    play: (mp, tracks) => mp.playTrack(tracks.first,
        playlistTracks: tracks, playlistId: y.browseId),
    extraRows: [
      M3CollectionRow(
        icon: Icons.library_add_rounded,
        label: 'Save a copy to your playlists',
        onTap: (c) async {
          if (!c.host.mounted) return;
          final tell = m3Teller(c.host);
          tell('Copying ${y.title}');
          final made = await c.music.saveYouTubePlaylistCopy(y);
          tell(made == null
              ? 'Could not copy ${y.title}'
              : 'Saved a copy, ${m3Count(made.tracks.length)}');
        },
      ),
    ],
  );
}

/// Makes a playlist, or changes [existing]. Null if the listener left.
Future<Playlist?> showM3PlaylistEditor(BuildContext context,
        {Playlist? existing}) =>
    openM3Sheet<Playlist>(
      context,
      label: existing == null ? 'New playlist' : 'Edit playlist',
      initialFraction: .75,
      builder: (sheet, scroll) =>
          _Editor(scroll: scroll, existing: existing),
    );

class _Editor extends StatefulWidget {
  const _Editor({required this.scroll, this.existing});

  final ScrollController scroll;
  final Playlist? existing;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _about =
      TextEditingController(text: widget.existing?.description ?? '');
  late String _image = widget.existing?.imageUrl ?? '';
  final _picked = <String>[];
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _fromDevice() async {
    final path = await pickAndStorePlaylistCover();
    if (path == null || !mounted) return;
    _picked.add(path);
    setState(() => _image = path);
  }

  Future<void> _save() async {
    if (_saving || _name.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final music = context.read<MusicProvider>();
    final existing = widget.existing;
    Playlist? result;
    if (existing != null) {
      await music.updatePlaylist(existing.id,
          name: _name.text, description: _about.text, imageUrl: _image);
      result = music.playlistById(existing.id);
      final old = existing.imageUrl;
      if (old.isNotEmpty && old != _image) await deleteStoredCover(old);
    } else {
      result = await music.createPlaylistWith(
          name: _name.text,
          imageUrl: _image.isEmpty ? null : _image,
          description: _about.text);
    }
    // Pictures picked and then replaced belong to nobody.
    for (final path in _picked) {
      if (path != _image) await deleteStoredCover(path);
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final covers = {
      for (final t in widget.existing?.tracks ?? const <Track>[])
        if (t.albumArtUrl.isNotEmpty) t.albumArtUrl,
    }.take(12).toList();
    InputDecoration field(String label) => InputDecoration(
          labelText: label,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(M3Corners.medium)),
        );
    return ListView(
      controller: widget.scroll,
      padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom +
              MediaQuery.paddingOf(context).bottom +
              16),
      children: [
        M3SheetHeading(
            widget.existing == null ? 'New playlist' : 'Edit playlist'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
                decoration: field('Name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _about,
                maxLines: 3,
                minLines: 1,
                decoration: field('Description'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  M3Button(
                    label: 'Picture from device',
                    icon: Icons.photo_library_rounded,
                    variant: M3ButtonVariant.tonal,
                    onPressed: _fromDevice,
                  ),
                  if (_image.isNotEmpty)
                    M3Button(
                      label: 'Remove picture',
                      variant: M3ButtonVariant.text,
                      onPressed: () => setState(() => _image = ''),
                    ),
                ],
              ),
              if (covers.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 64,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: covers.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, i) => M3Press(
                      onTap: () => setState(() => _image = covers[i]),
                      selected: _image == covers[i],
                      semanticLabel: 'Use song cover ${i + 1}',
                      builder: (context, pressed, states) => ClipRRect(
                        borderRadius: BorderRadius.circular(
                            _image == covers[i]
                                ? M3Corners.extraExtraLarge
                                : M3Corners.small),
                        child: SizedBox.square(
                            dimension: 64, child: M3Art(covers[i])),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              M3Button(
                label: widget.existing == null ? 'Create' : 'Save',
                size: M3ButtonSize.medium,
                onPressed:
                    _name.text.trim().isEmpty || _saving ? null : _save,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Songs of a playlist that are not on the phone yet, asked for.
void m3DownloadPlaylist(BuildContext context, Playlist p) {
  final music = context.read<MusicProvider>();
  final todo = music.notYetDownloaded(p.tracks);
  m3Teller(context)(downloadMessage(p.tracks, todo));
  if (todo.isNotEmpty) unawaited(music.downloadTracks(todo));
}
