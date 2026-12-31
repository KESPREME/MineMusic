import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../models/track.dart';

/// What [PaletteService] read from a cover, and whether from the phone.
typedef _Read = ({PaletteGenerator palette, bool local});

/// Artwork source decision returned by the injected [artSourceResolver].
class PaletteArtSource {
  final ImageProvider? provider;
  final bool isLocalFile;
  /// Non-null when a legacy artwork path was recovered and persisted.
  final String? recoveredArtPath;
  const PaletteArtSource({
    required this.provider,
    required this.isLocalFile,
    this.recoveredArtPath,
  });
}

/// Owns album-palette generation, caching (LRU 15) and track-race guarding.
///
/// The provider injects context: which image to analyze, whether the app is
/// backgrounded, where to feed album-adaptive accents, and the proactive
/// artwork-backfill hook. Zero playback knowledge.
class PaletteService extends ChangeNotifier {
  PaletteService({
    required this.artSourceResolver,
    required this.feedAlbumAccent,
    required this.isInBackground,
    required this.backfillArtwork,
  });

  final Future<PaletteArtSource> Function(Track track) artSourceResolver;
  final void Function(PaletteGenerator palette) feedAlbumAccent;
  final bool Function() isInBackground;
  final Future<void> Function(Track track) backfillArtwork;

  static const int _cacheLimit = 15;

  PaletteGenerator? _paletteGenerator;
  PaletteGenerator? get palette => _paletteGenerator;

  /// The song [palette] belongs to. A change of song keeps the colours until
  /// the next song's are ready, so that they change once.
  String? get trackId => _trackId;
  String? _trackId;

  final Map<String, PaletteGenerator> _cache = {};

  void clear() {
    _trackId = null;
    _paletteGenerator = null;
    notifyListeners();
  }

  void clearForEmptyArt() {
    _trackId = null;
    _paletteGenerator = null;
    clearAlbumAccentOnEmptyArt?.call();
    notifyListeners();
  }

  /// Overridden by the owner when accent feeding must reset to null.
  void Function()? clearAlbumAccentOnEmptyArt;

  /// Songs whose cover was read from the network and not yet offered to
  /// [backfillArtwork]: one read ahead is offered when its turn comes.
  final Set<String> _unsaved = {};

  void _offerArtwork(Track track) {
    if (_unsaved.remove(track.id)) unawaited(backfillArtwork(track));
  }

  /// Colours being read, so that one asked for twice is read once.
  final Map<String, Future<_Read>> _reading = {};

  /// Reads [track]'s colours into the cache ahead of time and shows nothing:
  /// the change to that song then has them at once. Null if it has none, or
  /// they cannot be read.
  Future<PaletteGenerator?> prepare(Track track) async {
    if (track.albumArtUrl.isEmpty || isInBackground()) return null;
    final cached = _cache[track.id];
    if (cached != null) return cached;
    try {
      return (await _read(track)).palette;
    } catch (e) {
      if (kDebugMode) debugPrint('PaletteService: Could not read ahead ${track.trackName}: $e');
      return null;
    }
  }

  Future<_Read> _read(Track track) => _reading[track.id] ??= () async {
        try {
          final source = await artSourceResolver(track);
          ImageProvider? imageProvider = source.provider;
          if (imageProvider != null && source.recoveredArtPath != null) {
            if (kDebugMode) {
              debugPrint('PaletteService: Recovered legacy art for ${track.trackName}');
            }
          }

          imageProvider ??= NetworkImage(track.albumArtUrl);

          final gen = await PaletteGenerator.fromImageProvider(
            ResizeImage(imageProvider, width: 100, height: 100),
            maximumColorCount: 15,
          );
          if (_cache.length > _cacheLimit) {
            final oldest = _cache.keys.first;
            _cache.remove(oldest);
            _unsaved.remove(oldest);
          }
          _cache[track.id] = gen;
          source.isLocalFile
              ? _unsaved.remove(track.id)
              : _unsaved.add(track.id);
          return (palette: gen, local: source.isLocalFile);
        } finally {
          unawaited(_reading.remove(track.id));
        }
      }();

  Future<void> updateForTrack(Track track) async {
    if (track.albumArtUrl.isEmpty) {
      _trackId = track.id;
      _paletteGenerator = null;
      clearAlbumAccentOnEmptyArt?.call();
      notifyListeners();
      return;
    }

    // BATTERY: skip expensive palette work while backgrounded.
    if (isInBackground()) {
      if (kDebugMode) debugPrint('PaletteService: Skipping palette generation (background)');
      return;
    }

    final trackId = track.id;

    // 1. Cache hit for instant update.
    final cached = _cache[trackId];
    if (cached != null) {
      if (kDebugMode) debugPrint('PaletteService: Using cached palette for ${track.trackName}');
      _trackId = trackId;
      _paletteGenerator = cached;
      feedAlbumAccent(cached);
      notifyListeners();
      _offerArtwork(track);
      return;
    }

    try {
      if (kDebugMode) debugPrint('PaletteService: Generating palette for ${track.trackName}...');

      final (palette: gen, :local) = await _read(track);

      // Strict check: only apply if the same track is still current.
      if (isCurrentTrack(trackId)) {
        _trackId = trackId;
        _paletteGenerator = gen;
        feedAlbumAccent(gen);

        notifyListeners();
        if (kDebugMode) {
          debugPrint('PaletteService: Palette updated for ${track.trackName} (${local ? "Local" : "Network"})');
        }

        // PROACTIVE: backfill local artwork for downloaded tracks.
        _offerArtwork(track);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('PaletteService: Error generating palette for ${track.trackName}: $e');
      // No colours of its own: the default ones, not the song before's.
      if (isCurrentTrack(trackId)) {
        _trackId = trackId;
        _paletteGenerator = null;
        clearAlbumAccentOnEmptyArt?.call();
        notifyListeners();
      }
    }
  }

  /// Set by the owner so the service can race-guard without owning playback.
  bool Function(String trackId)? isCurrentTrackImpl;
  bool isCurrentTrack(String trackId) => isCurrentTrackImpl?.call(trackId) ?? false;
}
