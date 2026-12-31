// A stand-in session for the tests of the switch a transition makes: a provider
// whose song, position and engine state are set by hand, with the handover
// announced in the order the real provider announces it (the song is the new one
// first, then the signal, then the notify).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:music_streaming_app/models/session_handover.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';

/// The plugins the provider under [StageProvider] talks to, answered.
void mockStagePlugins() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (call) async => null);
}

Track stageTrack(String id, String title, String artist, {String art = ''}) => Track(
      id: id,
      trackName: title,
      artistName: artist,
      albumName: 'Album',
      previewUrl: '',
      albumArtUrl: art,
    );

class StageProvider extends MusicProvider {
  StageProvider({required this.outgoing, required this.incoming}) {
    track = outgoing;
  }

  final Track outgoing;
  final Track incoming;
  late Track track;
  Duration total = const Duration(minutes: 3, seconds: 24);
  Duration at = const Duration(minutes: 3, seconds: 9);
  final Set<String> liked = <String>{};
  bool playing = true;

  final StreamController<Duration> positions = StreamController<Duration>.broadcast();
  final StreamController<Duration> seeks = StreamController<Duration>.broadcast();
  final ValueNotifier<SessionHandover?> handovers = ValueNotifier<SessionHandover?>(null);
  int _serial = 0;

  @override
  Track? get currentTrack => track;
  @override
  bool get isPlaying => playing;
  @override
  Duration get duration => total;
  @override
  Duration get position => at;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<Duration> get seekEvents => seeks.stream;
  @override
  ValueListenable<SessionHandover?> get sessionHandover => handovers;
  @override
  bool get isLoadingLyrics => false;
  @override
  bool get isMiniPlayerVisible => false;
  @override
  bool isSongLiked(String trackId) => liked.contains(trackId);

  /// The mix, planned over the last stretch of the outgoing song.
  void plan() {
    transitions.upcoming.value = UpcomingMix(
      currentId: outgoing.id,
      nextId: incoming.id,
      durationMs: total.inMilliseconds,
      kind: PlanKind.beatmatched,
      reason: 'test',
      startAtMs: total.inMilliseconds - 20000,
      endAtMs: total.inMilliseconds - 6000,
    );
  }

  /// The engine's word on the mix.
  void mixing(double progress, {bool handedOff = false, bool isMix = true}) {
    transitions.ui.value = TransitionUiState(
      phase: TransitionPhase.fading,
      progress: progress,
      outgoingId: outgoing.id,
      incomingId: incoming.id,
      isMix: isMix,
      handedOff: handedOff,
      spanMs: 14000,
    );
  }

  void idle() => transitions.ui.value = TransitionUiState.idle;

  /// The position reading moves, as the player reports it.
  void tick(Duration to) {
    at = to;
    positions.add(to);
  }

  /// The transition moves the session on to [to], at [position] of its [length].
  void handOff({
    Track? to,
    Duration position = const Duration(seconds: 32),
    Duration length = const Duration(minutes: 3, seconds: 20),
  }) {
    final from = track;
    track = to ?? incoming;
    at = position;
    total = length;
    transitions.upcoming.value = null;
    mixing(0.5, handedOff: true);
    handovers.value = SessionHandover(serial: ++_serial, fromId: from.id, toId: track.id);
    notifyListeners();
  }

  /// The listener changes the song: no handover.
  void skip(Track to, {Duration position = Duration.zero}) {
    idle();
    track = to;
    at = position;
    notifyListeners();
  }

  void seek(Duration to) {
    at = to;
    seeks.add(to);
    positions.add(to);
  }

  void close() {
    positions.close();
    seeks.close();
  }
}
