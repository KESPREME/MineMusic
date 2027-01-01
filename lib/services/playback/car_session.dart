import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import '../../models/track.dart';
import 'car_art.dart';
import 'car_browser.dart';

/// The player becomes available after the local library and saved session.
class CarPlayer {
  const CarPlayer({
    required this.library,
    required this.start,
    required this.resume,
    required this.skip,
    required this.action,
    required this.refresh,
    required this.current,
  });

  final Future<CarLibrary> Function({required bool home}) library;
  final Future<bool> Function(CarSelection selection) start;
  final Future<bool> Function() resume;
  final Future<bool> Function(Track track) skip;
  final void Function(String name) action;
  final VoidCallback refresh;
  final Track? Function() current;
}

mixin CarSession on BaseAudioHandler {
  final _ready = Completer<void>();
  CarPlayer? _player;
  bool carActive = false;
  int _request = 0;
  int? carIndex;
  List<Track> _tracks = const [];
  bool _liked = false;

  late final browser = CarBrowser(
      ({required home}) async => (await _connect()).library(home: home),
      cover: CarArt.cover);

  void attachCar(CarPlayer player) {
    _player = player;
    if (!_ready.isCompleted) _ready.complete();
  }

  void detachCar() {
    cancelCarRequest();
    _player = null;
    _tracks = const [];
    browser.clear();
    carActive = false;
  }

  Future<CarPlayer> _connect() async {
    await _ready.future.timeout(const Duration(seconds: 10));
    final player = _player!;
    if (!carActive) {
      carActive = true;
      player.refresh();
    }
    return player;
  }

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId,
          [Map<String, dynamic>? options]) =>
      browser.children(parentMediaId, options);

  @override
  Future<List<MediaItem>> search(String query,
          [Map<String, dynamic>? extras]) =>
      browser.search(query, extras);

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    final row = browser.select(mediaId);
    if (row == null) return null;
    final song = row.tracks[row.index];
    return carSong(
        song, mediaId, await CarArt.cover(song.id, song.albumArtUrl));
  }

  void cancelCarRequest() => _request++;

  Future<void> _play(Future<bool> Function(CarPlayer, int) command) async {
    final request = ++_request;
    try {
      final player = await _connect();
      if (request != _request) return;
      if (await command(player, request)) return;
    } catch (_) {
      // Don't expose a transport exception or a URL on the dashboard.
    }
    if (request != _request) return;
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.error,
      errorCode: 1,
      errorMessage: 'Couldn’t play that. Try another song or Downloads.',
    ));
  }

  @override
  Future<void> playFromMediaId(String mediaId,
          [Map<String, dynamic>? extras]) =>
      _play((player, _) async {
        final row = browser.select(mediaId);
        if (row == null) return false;
        return player.start(row);
      });

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) =>
      _play((player, request) async {
        final text = carQuery(query, extras);
        if (text == null) return false;
        if (text.isEmpty && player.current() != null) return player.resume();
        final tracks =
            await browser.find(text).timeout(const Duration(seconds: 7));
        if (request != _request || tracks.isEmpty) return false;
        return player.start((
          tracks: tracks,
          index: 0,
          title: text.isEmpty ? 'Quick picks' : 'Search results'
        ));
      });

  @override
  Future<void> skipToQueueItem(int index) => _play((player, _) async {
        if (index < 0 || index >= _tracks.length) return false;
        return player.skip(_tracks[index]);
      });

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (carActive && const {'like', 'shuffle', 'repeat'}.contains(name)) {
      _player?.action(name);
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    await _connect();
    if ((shuffleMode != AudioServiceShuffleMode.none) !=
        (playbackState.value.shuffleMode != AudioServiceShuffleMode.none)) {
      _player?.action('shuffle');
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _player?.action('repeat.${repeatMode.name}');
  }

  List<MediaControl> get carControls => _controls(
      playbackState.value.shuffleMode, playbackState.value.repeatMode);

  List<MediaControl> _controls(
          AudioServiceShuffleMode shuffle, AudioServiceRepeatMode repeat) =>
      [
        if (carActive && carIndex != null) ...[
          MediaControl.custom(
              name: 'like',
              label: _liked ? 'Unlike' : 'Like',
              androidIcon:
                  _liked ? 'drawable/car_liked' : 'drawable/car_likes'),
          MediaControl.custom(
              name: 'shuffle',
              label: shuffle == AudioServiceShuffleMode.none
                  ? 'Shuffle'
                  : 'Turn shuffle off',
              androidIcon: 'drawable/car_shuffle'),
          MediaControl.custom(
              name: 'repeat',
              label: 'Repeat ${repeat.name}',
              androidIcon: 'drawable/car_repeat'),
        ],
      ];

  /// The engine only buffers a few songs. Use the provider's actual running
  /// order while browsing, including hand-picked songs between album tracks.
  void syncCar(List<Track> tracks, int? index,
      {required bool liked, required bool shuffle, required String repeat}) {
    if (!carActive) return;
    final mode =
        shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none;
    final loop = AudioServiceRepeatMode.values.asNameMap()[repeat] ??
        AudioServiceRepeatMode.none;
    final previous = playbackState.value;
    final changed = !listEquals(tracks, _tracks);
    if (!changed &&
        index == carIndex &&
        liked == _liked &&
        mode == previous.shuffleMode &&
        loop == previous.repeatMode) {
      return;
    }
    _liked = liked;
    carIndex = index;
    if (changed) {
      _tracks = tracks;
      queue.add([for (final t in tracks) carSong(t, t.id, null)]);
    }
    playbackState.add(previous.copyWith(
      queueIndex: index,
      shuffleMode: mode,
      repeatMode: loop,
      controls: [
        ...previous.controls.where((c) => c.customAction == null),
        ..._controls(mode, loop),
      ],
    ));
  }
}
