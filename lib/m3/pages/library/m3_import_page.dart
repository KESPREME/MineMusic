import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../models/playlist.dart';
import '../../../providers/music_provider.dart';
import '../../../services/spotify_public.dart' show SpotifyPublicException;
import '../../../services/spotify_service.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_track_row.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import 'm3_library_parts.dart';
import 'm3_playlist_actions.dart';
import '../m3_art.dart';

/// One finished import.
class M3ImportResult {
  const M3ImportResult({
    required this.playlist,
    required this.matched,
    required this.total,
    this.updated = false,
    this.spotifyTotal,
  });

  final Playlist playlist;
  final int matched;
  final int total;

  /// It replaced a copy imported before.
  final bool updated;

  /// How many songs it has on Spotify, when more than could be read.
  final int? spotifyTotal;

  String get summary {
    final left = total - matched;
    final base = total == 0
        ? 'No songs in this playlist'
        : left == 0
            ? (total == 1 ? '1 song matched' : 'All $total songs matched')
            : '$matched of $total matched · $left will be looked up when played';
    final all = spotifyTotal;
    return all != null && all > total
        ? '$base · Spotify shared $total of its $all songs'
        : base;
  }
}

typedef _Job = ({
  String id,
  String name,
  Future<({Playlist playlist, int? total})> Function(
      void Function(int done, int total) onProgress,
      bool Function() isCancelled) load,
});

const String _badLink = 'That does not look like a Spotify playlist link.';

/// Spotify playlists brought over, by link or from a signed-in account.
class M3ImportPage extends StatefulWidget {
  const M3ImportPage({super.key, this.service, this.configured});

  /// For tests.
  final SpotifyService? service;
  final bool? configured;

  @override
  State<M3ImportPage> createState() => _M3ImportPageState();
}

class _M3ImportPageState extends State<M3ImportPage> {
  late final SpotifyService _spotify = widget.service ?? SpotifyService();
  final _link = TextEditingController();

  bool _connecting = false;
  String? _connectError;
  List<Map<String, dynamic>>? _lists;
  final _picked = <String>{};

  bool _importing = false;
  bool _cancel = false;
  bool _reading = false;
  String _name = '';
  int _done = 0;
  int _total = 0;
  int _at = 0;
  int _count = 0;
  String? _error;
  final _results = <M3ImportResult>[];

  bool get _configured => widget.configured ?? SpotifyService.isConfigured;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  static String _friendly(Object e) {
    final s = e.toString();
    if (e is SpotifyPublicException) return s;
    if (s.contains('cancel')) return 'Spotify sign-in was cancelled.';
    if (s.contains('Network') ||
        s.contains('Socket') ||
        s.contains('Timeout')) {
      return 'No connection. Check your network and try again.';
    }
    if (s.contains('credentials missing')) {
      return 'Spotify import is not set up in this build.';
    }
    return 'Spotify did not answer. Try again in a moment.';
  }

  static String _imageOf(Map<String, dynamic> m) {
    final images = m['images'];
    if (images is List && images.isNotEmpty && images.first is Map) {
      return (images.first['url'] as String?) ?? '';
    }
    return '';
  }

  static String _nameOf(Map<String, dynamic> m) =>
      (m['name'] as String?) ?? 'Untitled';

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _connectError = null;
    });
    try {
      final lists = await _spotify.getUserPlaylists();
      if (mounted) {
        setState(() {
          _lists = lists;
          _connecting = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _connectError = _friendly(e);
        });
      }
    }
  }

  Future<void> _run(List<_Job> jobs) async {
    if (jobs.isEmpty || _importing) return;
    final music = context.read<MusicProvider>();
    setState(() {
      _importing = true;
      _cancel = false;
      _error = null;
      _count = jobs.length;
    });
    for (var i = 0; i < jobs.length; i++) {
      if (_cancel || !mounted) break;
      final job = jobs[i];
      setState(() {
        _at = i;
        _name = job.name;
        _done = _total = 0;
        _reading = false;
      });
      try {
        final existed = music.playlistById(job.id) != null;
        final loaded = await job.load((done, total) {
          if (!mounted) return;
          setState(() {
            _reading = false;
            _done = done;
            _total = total;
          });
        }, () => _cancel || !mounted);
        final playlist = loaded.playlist;
        await music.importPlaylist(playlist);
        if (!mounted) return;
        setState(() => _results.insert(
              0,
              M3ImportResult(
                playlist: playlist,
                matched: playlist.tracks
                    .where((t) => t.source == 'youtube')
                    .length,
                total: playlist.tracks.length,
                updated: existed,
                spotifyTotal: loaded.total,
              ),
            ));
      } on ImportCancelled {
        break;
      } catch (e) {
        if (!mounted) return;
        setState(
            () => _error = 'Could not import $_name. ${_friendly(e)}');
      }
    }
    if (!mounted) return;
    setState(() {
      _importing = false;
      _picked.clear();
    });
  }

  /// Read without an account first; the signed-in API only if that fails and
  /// this build has credentials.
  Future<void> _importLink() async {
    if (_importing) return;
    final id = spotifyPlaylistIdFrom(_link.text);
    if (id == null) {
      setState(() => _error = _badLink);
      return;
    }
    FocusScope.of(context).unfocus();
    await _run([
      (
        id: id,
        name: 'Spotify playlist',
        load: (onProgress, isCancelled) async {
          try {
            return await _spotify.getPublicPlaylistWithTracks(
              id,
              onName: (name) {
                if (mounted) setState(() => _name = name);
              },
              onReading: (read, total) {
                if (!mounted) return;
                setState(() {
                  _reading = true;
                  _done = read;
                  _total = total;
                });
              },
              onProgress: onProgress,
              isCancelled: isCancelled,
            );
          } on ImportCancelled {
            rethrow;
          } catch (e) {
            if (!_configured) rethrow;
            final meta = await _spotify.getPlaylistMetadata(id);
            final name = (meta['name'] as String?) ?? 'Spotify playlist';
            if (mounted) setState(() => _name = name);
            final playlist = await _spotify.getPlaylistWithTracks(
                id, name, _imageOf(meta),
                onProgress: onProgress, isCancelled: isCancelled);
            return (playlist: playlist, total: null);
          }
        },
      ),
    ]);
    if (mounted && _error == null && !_cancel) _link.clear();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    _link.text = text;
    // Pasting a link is what the listener came to do.
    if (spotifyPlaylistIdFrom(text) != null) {
      await _importLink();
    } else {
      setState(() => _error = _badLink);
    }
  }

  void _importPicked() => _run([
        for (final m in _lists ?? const <Map<String, dynamic>>[])
          if (_picked.contains(m['id']))
            (
              id: m['id'] as String,
              name: _nameOf(m),
              load: (onProgress, isCancelled) => _spotify
                  .getPlaylistWithTracks(
                      m['id'] as String, _nameOf(m), _imageOf(m),
                      onProgress: onProgress, isCancelled: isCancelled)
                  .then((p) => (playlist: p, total: null)),
            ),
      ]);

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final lists = _lists;
    final quiet =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    final errorText =
        type.baseline.bodyMedium!.copyWith(color: scheme.error);

    Widget padded(Widget child) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: child,
          ),
        );

    return PopScope(
      // Leaving in the middle stops it cleanly between songs.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel = true;
      },
      child: Stack(
        children: [
          M3Page(
            title: 'Import from Spotify',
            subtitle: 'Every song is matched on YouTube Music',
            slivers: [
              if (_importing)
                padded(_Progress(
                  name: _name,
                  line: _cancel
                      ? 'Stopping'
                      : _total == 0
                          ? 'Reading the playlist'
                          : _reading
                              ? 'Reading songs $_done of $_total'
                              : 'Matching $_done of $_total songs',
                  value: _total == 0 ? null : _done / _total,
                  position:
                      _count > 1 ? 'Importing ${_at + 1} of $_count' : null,
                  onCancel: _cancel
                      ? null
                      : () => setState(() => _cancel = true),
                )),
              if (_error case final error?)
                padded(Semantics(
                    liveRegion: true,
                    child: Text(error, style: errorText))),
              if (_results.isNotEmpty) ...[
                const SliverToBoxAdapter(
                    child: M3SectionHeading('Imported')),
                padded(M3RowGroup(children: [
                  for (final r in _results)
                    M3TrackRow(
                      title:
                          '${r.updated ? 'Updated' : 'Imported'} ${r.playlist.name}',
                      subtitle: r.summary,
                      cover: ColoredBox(
                        color: scheme.primaryContainer,
                        child: Icon(Icons.check_rounded,
                            color: scheme.onPrimaryContainer),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => m3PlaylistPage(
                                  music.playlistById(r.playlist.id) ??
                                      r.playlist))),
                    ),
                ])),
              ],
              const SliverToBoxAdapter(
                  child: M3SectionHeading('Paste a playlist link')),
              padded(TextField(
                controller: _link,
                enabled: !_importing,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _importLink(),
                decoration: InputDecoration(
                  labelText: 'Playlist link',
                  border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(M3Corners.large)),
                  suffixIcon: M3IconButton(
                    icon: Icons.content_paste_rounded,
                    semanticLabel: 'Paste',
                    onPressed: _importing ? null : _paste,
                  ),
                ),
              )),
              padded(ListenableBuilder(
                listenable: _link,
                builder: (context, _) => M3Button(
                  label: 'Import',
                  icon: Icons.download_rounded,
                  size: M3ButtonSize.medium,
                  onPressed: _link.text.trim().isEmpty || _importing
                      ? null
                      : _importLink,
                ),
              )),
              padded(Text(
                  'In Spotify choose Share, then Copy link. Any public playlist works, no sign-in needed.',
                  style: quiet)),
              const SliverToBoxAdapter(
                  child: M3SectionHeading('Your Spotify playlists')),
              if (!_configured)
                padded(Text(
                    'Signing in to Spotify is not available in this build. Public playlist links above work without it.',
                    style: quiet))
              else if (lists == null) ...[
                padded(Text(
                    'Sign in to see the playlists you made and follow.',
                    style: quiet)),
                padded(M3Button(
                  label: _connecting ? 'Connecting' : 'Connect Spotify',
                  variant: M3ButtonVariant.tonal,
                  size: M3ButtonSize.medium,
                  onPressed: _connecting || _importing ? null : _connect,
                )),
                if (_connectError case final error?)
                  padded(Text(error, style: errorText)),
              ] else if (lists.isEmpty)
                padded(Text('No playlists on this Spotify account.',
                    style: quiet))
              else ...[
                SliverToBoxAdapter(
                  child: M3SectionHeading(
                    m3Count(lists.length, 'playlist'),
                    actionLabel: _picked.length == lists.length
                        ? 'Deselect all'
                        : 'Select all',
                    onAction: _importing
                        ? null
                        : () => setState(() {
                              if (_picked.length == lists.length) {
                                _picked.clear();
                              } else {
                                _picked.addAll(
                                    lists.map((m) => m['id'] as String));
                              }
                            }),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: M3RowGroup.sliver(
                    itemCount: lists.length,
                    itemBuilder: (context, i) =>
                        _row(lists[i], music),
                  ),
                ),
              ],
              if (_picked.isNotEmpty)
                const SliverToBoxAdapter(child: SizedBox(height: 72)),
            ],
          ),
          if (_picked.isNotEmpty && !_importing)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 16,
              child: M3Button(
                label: 'Import ${m3Count(_picked.length, 'playlist')}',
                size: M3ButtonSize.medium,
                onPressed: _importPicked,
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(Map<String, dynamic> m, MusicProvider music) {
    final id = m['id'] as String;
    final tracks = m['tracks'];
    final count =
        tracks is Map && tracks['total'] is int ? tracks['total'] as int : null;
    final owner =
        m['owner'] is Map ? m['owner']['display_name'] as String? : null;
    final picked = _picked.contains(id);
    return M3TrackRow(
      title: _nameOf(m),
      subtitle: [
        if (count != null) m3Count(count),
        if (owner != null && owner.isNotEmpty) 'by $owner',
        if (music.playlistById(id) != null)
          'Imported, importing again updates it',
      ].join(' · '),
      cover: M3Art(_imageOf(m), icon: Icons.queue_music_rounded),
      selected: picked,
      onTap: _importing
          ? null
          : () => setState(
              () => picked ? _picked.remove(id) : _picked.add(id)),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.name,
    required this.line,
    required this.value,
    required this.position,
    required this.onCancel,
  });

  final String name;
  final String line;
  final double? value;
  final String? position;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final ink = scheme.onSecondaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(M3Corners.extraLarge),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${position ?? 'Importing'}: $name',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: type.emphasized.titleMedium!.copyWith(color: ink),
            ),
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: Text(line,
                  style: type.baseline.bodyMedium!.copyWith(color: ink)),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: value,
              minHeight: 8,
              borderRadius: BorderRadius.circular(M3Corners.extraSmall),
              semanticsLabel: line,
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: M3Button(
                label: 'Cancel',
                variant: M3ButtonVariant.text,
                onPressed: onCancel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
