part of '../music_provider.dart';

extension _CarPlayer on MusicProvider {
  void _attachCar() {
    MineAudioHandler.shared?.attachCar(CarPlayer(
      library: _carLibrary,
      refresh: _syncCar,
      current: () => currentTrack,
      start: _startFromCar,
      resume: () async {
        await resumeTrack();
        return _carStarted;
      },
      skip: (track) async {
        await playQueued(track);
        return _carStarted;
      },
      action: (name) {
        switch (name) {
          case 'like':
            final song = currentTrack;
            if (song != null) toggleLike(song);
          case 'shuffle':
            toggleShuffle();
          case 'repeat':
            cycleRepeatMode();
          case 'repeat.none':
            setRepeatMode(RepeatMode.off);
          case 'repeat.one':
            setRepeatMode(RepeatMode.one);
          case 'repeat.group':
          case 'repeat.all':
            setRepeatMode(RepeatMode.all);
        }
      },
    ));
  }

  bool get _carStarted =>
      _audioService.hasLoadedSource || isPlaying || isLoadingTrack;

  Future<bool> _startFromCar(CarSelection selection) async {
    final song = selection.tracks[selection.index];
    final id = MusicProvider.contextNamed(selection.title);
    if (currentTrack?.id == song.id) {
      // A car's Play command is never the phone's tap-to-pause gesture.
      _setPlaybackContext(selection.tracks, playlistId: id);
      _queueEdited();
      if (!isPlaying) await resumeTrack();
    } else {
      await playTrackList(selection.tracks,
          initialIndex: selection.index, playlistId: id);
    }
    return currentTrack?.id == song.id && _carStarted;
  }

  void _syncCar() {
    final handler = MineAudioHandler.shared;
    if (handler == null || !handler.carActive) return;
    final current = currentTrack;
    final before = currentIndex.clamp(0, 16);
    handler.syncCar([
      if (current != null) ...[
        if (before > 0)
          ..._getActivePlaylist().skip(currentIndex - before).take(before),
        current,
        ..._comingUp().take(63 - before),
      ]
    ], current == null ? null : before,
        liked: current != null && isSongLiked(current.id),
        shuffle: shuffleEnabled,
        repeat: repeatMode.name);
  }

  Future<CarLibrary> _carLibrary({required bool home}) async {
    if (home && !_cutOff && homeFeed == null && quickPicks.isEmpty) {
      final ready = Completer<void>();
      void check() {
        if (!ready.isCompleted &&
            (homeFeed != null ||
                quickPicks.isNotEmpty ||
                isHomeLoadExhausted)) {
          ready.complete();
        }
      }

      addListener(check);
      try {
        await ready.future
            .timeout(const Duration(seconds: 3), onTimeout: () {});
      } finally {
        removeListener(check);
      }
    }
    final mixes = <String, CarMix>{};
    for (final section in homeFeed?.sections ?? const <HomeSection>[]) {
      for (final item in section.items) {
        final id = item.browseId?.replaceFirst(RegExp('^VL'), '');
        if (id != null &&
            id.startsWith('RD') &&
            !id.startsWith('RDCLAK') &&
            !id.startsWith('RDAMVM')) {
          mixes[id] = (id: id, title: item.title, cover: item.artworkUrl);
        }
      }
    }
    return CarLibrary(
      downloads: await getDownloadedTracks(),
      offline: _cutOff,
      signedIn: isLoggedIn,
      current: currentTrack,
      quick: quickPicks,
      history: recentlyPlayed,
      local: localTracks,
      likes: likedSongs,
      playlists: userPlaylists,
      mixes: mixes.values.toList(),
      mix: (id) => _innerTubeService.getMixTracks(id),
      search: (q) =>
          _innerTubeService.searchSongs(q, limit: CarBrowser.pageSize),
    );
  }
}
