import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../widgets/playlist/add_songs_sheet.dart' show suggestedSongs;
import '../../../widgets/playlist/playlist_cover.dart'
    show playlistCollageCovers;
import '../../../widgets/playlist/playlist_cover_store.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_connected_group.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_press.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_track_row.dart';
import '../m3_song_cover.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import 'm3_detail_art.dart';

typedef M3CoverPicker = Future<String?> Function();

/// Names a new playlist, or changes one. Answers with it, or null.
Future<Playlist?> showM3PlaylistEditSheet(
  BuildContext context, {
  Playlist? existing,
  List<Track> initialTracks = const [],
  String? initialName,
  M3CoverPicker picker = pickAndStorePlaylistCover,
}) =>
    openM3Sheet<Playlist>(
      context,
      label: existing == null ? 'New playlist' : 'Edit playlist',
      builder: (context, controller) => _Edit(
          existing: existing,
          initialTracks: initialTracks,
          initialName: initialName,
          picker: picker,
          controller: controller),
    );

class _Edit extends StatefulWidget {
  const _Edit({
    required this.existing,
    required this.initialTracks,
    required this.initialName,
    required this.picker,
    required this.controller,
  });

  final Playlist? existing;
  final List<Track> initialTracks;

  /// Put into the name field, chosen, so that typing replaces it.
  final String? initialName;
  final M3CoverPicker picker;
  final ScrollController? controller;

  @override
  State<_Edit> createState() => _EditState();
}

class _EditState extends State<_Edit> {
  late final _name = TextEditingController.fromValue(_named());

  TextEditingValue _named() {
    final text = widget.existing?.name ?? widget.initialName ?? '';
    return TextEditingValue(
      text: text,
      selection: widget.initialName == null
          ? const TextSelection.collapsed(offset: -1)
          : TextSelection(baseOffset: 0, extentOffset: text.length),
    );
  }
  late final _about =
      TextEditingController(text: widget.existing?.description ?? '');
  late String _image = widget.existing?.imageUrl ?? '';
  final _picked = <String>[];
  bool _saving = false;

  List<Track> get _songs => widget.existing?.tracks ?? widget.initialTracks;
  bool get _canSave => _name.text.trim().isNotEmpty && !_saving;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _fromDevice() async {
    final path = await widget.picker();
    if (path == null || !mounted) return;
    _picked.add(path);
    setState(() => _image = path);
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    final music = context.read<MusicProvider>();
    final existing = widget.existing;
    Playlist? result;
    if (existing != null) {
      final old = existing.imageUrl;
      await music.updatePlaylist(existing.id,
          name: _name.text, description: _about.text, imageUrl: _image);
      result = music.playlistById(existing.id);
      if (old.isNotEmpty && old != _image) await deleteStoredCover(old);
    } else {
      result = await music.createPlaylistWith(
        name: _name.text,
        tracks: widget.initialTracks,
        imageUrl: _image.isEmpty ? null : _image,
        description: _about.text,
      );
    }
    // Pictures picked and then replaced belong to nobody.
    for (final path in _picked) {
      if (path != _image) await deleteStoredCover(path);
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final covers = {
      for (final t in _songs)
        if (t.albumArtUrl.isNotEmpty) t.albumArtUrl,
    }.take(12).toList();
    InputDecoration field(String label) => InputDecoration(
          labelText: label,
          counterText: '',
          fillColor: scheme.surfaceContainerHighest,
        );
    final mosaic = _image.isEmpty
        ? playlistCollageCovers(Playlist(
            id: 'preview', name: '', imageUrl: '', tracks: _songs))
        : [_image];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        M3SheetHeading(
          widget.existing == null ? 'New playlist' : 'Edit playlist',
          trailing: M3Button(
              label: 'Save', onPressed: _canSave ? _save : null),
        ),
        Flexible(
          child: M3SheetScroll(
            controller: widget.controller,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius:
                          BorderRadius.circular(M3Corners.extraLarge),
                      child: SizedBox.square(
                          dimension: 144, child: M3Mosaic(mosaic)),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        M3Button(
                          label: 'Choose from device',
                          variant: M3ButtonVariant.text,
                          onPressed: _fromDevice,
                        ),
                        if (_image.isNotEmpty)
                          M3Button(
                            label: 'Remove image',
                            variant: M3ButtonVariant.text,
                            onPressed: () => setState(() => _image = ''),
                          ),
                      ],
                    ),
                    if (covers.isNotEmpty)
                      SizedBox(
                        height: 64,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: covers.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 8),
                          itemBuilder: (context, i) => M3Press(
                            onTap: () => setState(() => _image = covers[i]),
                            semanticLabel: 'Use cover ${i + 1}',
                            selected: _image == covers[i],
                            builder: (context, pressed, states) => ClipRRect(
                              borderRadius:
                                  BorderRadius.circular(M3Corners.medium),
                              child: SizedBox.square(
                                  dimension: 64,
                                  child: M3CoverImage(covers[i])),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _name,
                      autofocus: widget.existing == null,
                      maxLength: 60,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => setState(() {}),
                      decoration: field('Playlist name'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _about,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 200,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: field('Description'),
                    ),
                    if (widget.existing == null &&
                        widget.initialTracks.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        widget.initialTracks.length == 1
                            ? 'Starts with "${widget.initialTracks.first.trackName}"'
                            : 'Starts with ${widget.initialTracks.length} songs',
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium!
                            .copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Songs to put into a playlist: suggested, liked, or searched for.
Future<void> showM3AddSongsSheet(BuildContext context, String playlistId) =>
    openM3Sheet<void>(
      context,
      label: 'Add songs',
      expandable: true,
      initialFraction: .9,
      builder: (context, controller) =>
          _AddSongs(playlistId: playlistId, controller: controller),
    );

enum _Tab { suggested, liked, search }

class _AddSongs extends StatefulWidget {
  const _AddSongs({required this.playlistId, required this.controller});

  final String playlistId;
  final ScrollController? controller;

  @override
  State<_AddSongs> createState() => _AddSongsState();
}

class _AddSongsState extends State<_AddSongs> {
  _Tab _tab = _Tab.suggested;
  final _query = TextEditingController();
  Timer? _debounce;
  List<Track> _results = const [];
  bool _searching = false;
  bool _searched = false;
  bool _failed = false;
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    if (v.trim().isEmpty) {
      _generation++;
      setState(() {
        _results = const [];
        _searching = _searched = _failed = false;
      });
      return;
    }
    _debounce =
        Timer(M3Motion.typingRest, () => _run(v.trim()));
  }

  Future<void> _run(String query) async {
    final generation = ++_generation;
    setState(() {
      _searching = true;
      _failed = false;
    });
    var results = const <Track>[];
    var failed = false;
    try {
      results = await context.read<MusicProvider>().searchTracks(query);
    } catch (_) {
      failed = true;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _results = results;
      _searching = false;
      _searched = true;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final have = {
      for (final t in music.playlistById(widget.playlistId)?.tracks ??
          const <Track>[])
        t.id
    };
    final (shown, none) = switch (_tab) {
      _Tab.suggested => (
          suggestedSongs([
            music.recommendedTracks,
            music.quickPicks,
            music.trendingTracks
          ]),
          'Nothing to suggest yet. Play a few songs and check back.'
        ),
      _Tab.liked => (music.likedSongs, 'You have not liked any songs yet.'),
      _Tab.search => (
          _results,
          _failed
              ? 'Search failed. Check your connection and try again.'
              : _searched
                  ? 'No songs found for "${_query.text.trim()}"'
                  : 'Search for a song, artist or album.'
        ),
    };
    final waiting = _tab == _Tab.search && _searching;

    return CustomScrollView(
      controller: widget.controller,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              M3SheetHeading(
                'Add songs',
                trailing: M3Button(
                  label: 'Done',
                  variant: M3ButtonVariant.text,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: M3ConnectedGroup<_Tab>(
                  segments: const [
                    M3Segment(value: _Tab.suggested, label: 'Suggested'),
                    M3Segment(value: _Tab.liked, label: 'Liked'),
                    M3Segment(value: _Tab.search, label: 'Search'),
                  ],
                  selected: {_tab},
                  onChanged: (v) => setState(() => _tab = v.first),
                ),
              ),
              if (_tab == _Tab.search)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: M3SearchField(
                    controller: _query,
                    hint: 'Songs, artists, albums',
                    autofocus: true,
                    onChanged: _onQuery,
                  ),
                ),
            ],
          ),
        ),
        if (waiting)
          const SliverToBoxAdapter(
              child: Center(child: M3LoadingIndicator()))
        else if (shown.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(none,
                  textAlign: TextAlign.center,
                  style: M3Type.of(context).baseline.bodyLarge),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            sliver: M3RowGroup.sliver(
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final song = shown[i];
                final added = have.contains(song.id);
                void add() {
                  music.addTracksToPlaylist(widget.playlistId, [song]);
                }

                return M3TrackRow(
                  title: song.trackName,
                  subtitle: song.artistName,
                  cover: m3SongCover(song),
                  explicit: song.isExplicit,
                  onTap: added ? null : add,
                  trailing: M3IconButton(
                    icon: added ? Icons.check_rounded : Icons.add_rounded,
                    semanticLabel: added
                        ? '${song.trackName} is added'
                        : 'Add ${song.trackName}',
                    onPressed: added ? null : add,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
