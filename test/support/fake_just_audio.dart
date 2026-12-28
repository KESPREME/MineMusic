// A just_audio platform with no audio in it, so the real AudioPlayer (and the
// real AudioService over it) can be driven step by step.
//
// It copies what the Android side does with an error: the player goes idle and
// the error travels as a playback event with `errorCode`; ExoPlayer's
// "Source error" is code 0 whatever caused it.

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

class FakeJustAudio extends JustAudioPlatform {
  /// The players in the order they were created. Reactivating a deck after an
  /// error creates a new one, as on the phone.
  final List<FakeDeck> decks = <FakeDeck>[];

  /// URIs that fail to load.
  final Set<String> broken = <String>{};

  /// The newest player still alive.
  FakeDeck get deck => decks.lastWhere((d) => !d.disposed);

  /// Every load of every player: (uris, index, position).
  final List<({List<String> uris, int index, Duration at})> loads =
      <({List<String> uris, int index, Duration at})>[];

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final d = FakeDeck(this, request.id);
    decks.add(d);
    return d;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
      DisposePlayerRequest request) async {
    for (final d in decks) {
      if (d.id == request.id) d.disposed = true;
    }
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
          DisposeAllPlayersRequest request) async =>
      DisposeAllPlayersResponse();
}

class FakeDeck extends AudioPlayerPlatform {
  FakeDeck(this.owner, super.id);

  final FakeJustAudio owner;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final List<String> uris = <String>[];
  int index = 0;
  Duration position = Duration.zero;
  bool playing = false;
  bool disposed = false;
  ProcessingStateMessage state = ProcessingStateMessage.idle;

  /// How long an edit of the playlist takes to reach the player, as over the
  /// real platform channel.
  Duration editDelay = Duration.zero;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void _emit({int? errorCode, String? errorMessage}) {
    if (_events.isClosed) return;
    _events.add(PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: position,
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: null,
      errorCode: errorCode,
      errorMessage: errorMessage,
    ));
  }

  /// What the player does when the current item cannot be read or decoded.
  void fail({int code = 0, String message = 'Source error'}) {
    state = ProcessingStateMessage.idle;
    _emit(errorCode: code, errorMessage: message);
  }

  /// Plays on to [at].
  void playTo(Duration at) {
    position = at;
    state = ProcessingStateMessage.ready;
    _emit();
  }

  static String _uriOf(AudioSourceMessage m) => m is UriAudioSourceMessage
      ? m.uri
      : m is ClippingAudioSourceMessage
          ? _uriOf(m.child)
          : '';

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final source = request.audioSourceMessage;
    final children = source is ConcatenatingAudioSourceMessage
        ? source.children
        : <AudioSourceMessage>[source];
    uris
      ..clear()
      ..addAll(children.map(_uriOf));
    index = request.initialIndex ?? 0;
    position = request.initialPosition ?? Duration.zero;
    owner.loads.add((uris: List.of(uris), index: index, at: position));
    if (uris.isNotEmpty && owner.broken.contains(uris[index])) {
      fail();
      throw PlatformException(code: '0', message: 'Source error');
    }
    state = ProcessingStateMessage.ready;
    _emit();
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playing = true;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    playing = false;
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    index = request.index ?? index;
    position = request.position ?? Duration.zero;
    _emit();
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
      ConcatenatingInsertAllRequest request) async {
    if (editDelay > Duration.zero) await Future<void>.delayed(editDelay);
    uris.insertAll(request.index, request.children.map(_uriOf));
    if (request.index <= index && uris.length > request.children.length) {
      index += request.children.length;
    }
    _emit();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest request) async {
    if (editDelay > Duration.zero) await Future<void>.delayed(editDelay);
    uris.removeRange(request.startIndex, request.endIndex);
    if (request.startIndex < index) index -= 1;
    _emit();
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
          ConcatenatingMoveRequest request) async =>
      ConcatenatingMoveResponse();

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
          SetSkipSilenceRequest request) async =>
      SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
          SetShuffleModeRequest request) async =>
      SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest request) async =>
      SetShuffleOrderResponse();
  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
              SetAutomaticallyWaitsToMinimizeStallingRequest request) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse();
  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) async =>
      SetAndroidAudioAttributesResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    disposed = true;
    return DisposeResponse();
  }
}

/// The plugin channels a real AudioPlayer touches.
void mockAudioChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'), (call) async => null);
  messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.android_audio_manager'),
      (call) async => call.method == 'requestAudioFocus' ? true : null);
  messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.av_audio_session'),
      (call) async => null);
  messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => <String>['wifi']);
}
