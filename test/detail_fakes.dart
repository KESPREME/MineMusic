import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/album.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The real provider, with the detail pages' requests answered by hand.
class DetailProvider extends MusicProvider {
  final albums = <String, Completer<AlbumDetailData>>{};
  final byName = <String, Completer<Album?>>{};
  final artists = <Completer<ArtistDetailData>>[];
  final played = <List<String>>[];
  int startedAt = 0;
  int albumAsks = 0;
  bool offline = false;
  Track? playing;
  bool paused = true;

  @override
  bool get isOfflineMode => offline;

  @override
  Track? get currentTrack => playing;

  @override
  bool get isPlaying => !paused;

  /// What a test changes is announced the way the provider would.
  void setOffline(bool value) {
    offline = value;
    notifyListeners();
  }

  void setPlayback(Track? track, {bool isPlaying = false}) {
    playing = track;
    paused = !isPlaying;
    notifyListeners();
  }

  void reset() {
    albums.clear();
    byName.clear();
    ids.clear();
    artists.clear();
    played.clear();
    albumAsks = 0;
    offline = false;
    playing = null;
    paused = true;
  }

  @override
  Future<void> playTrackList(List<Track> tracks, {int initialIndex = 0, String? playlistId}) async {
    startedAt = initialIndex;
    played.add([for (final t in tracks) t.id]);
  }

  @override
  Future<AlbumDetailData> fetchAlbumPageData(String browseId) {
    albumAsks++;
    return (albums[browseId] = Completer<AlbumDetailData>()).future;
  }

  @override
  Future<List<Track>> fetchAlbumTracks(String albumBrowseId) async => [];

  /// The catalogue's albums, by name.
  final ids = <String, String>{};

  @override
  Future<String?> findAlbumId(String albumName, String artistName) async => ids[albumName];

  @override
  Future<Album?> loadAlbumByName(String albumName, String artistName) =>
      (byName[albumName] = Completer<Album?>()).future;

  @override
  Future<ArtistDetailData> fetchArtistPageData(String browseId) {
    final c = Completer<ArtistDetailData>();
    artists.add(c);
    return c.future;
  }

  @override
  Future<Map<String, dynamic>> fetchArtistDetails(String browseId) async => {};
}

/// Call from `setUpAll`: the provider, once it has finished starting.
Future<DetailProvider> startDetailProvider() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final ready = Completer<void>();
  final original = debugPrint;
  debugPrint = (msg, {wrapWidth}) {
    if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
  };
  final provider = DetailProvider();
  await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
  debugPrint = original;
  return provider;
}

/// A 400x900 app over [provider] showing [home].
Future<void> pumpDetailApp(
  WidgetTester tester,
  MusicProvider provider,
  Widget home, {
  GlobalKey<NavigatorState>? navigator,
  TransitionBuilder? builder,
}) async {
  tester.view.physicalSize = const Size(1200, 2700);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: provider,
    child: MaterialApp(navigatorKey: navigator, builder: builder, home: home),
  ));
}

/// Frames for a route to arrive and what follows it to run. Not pumpAndSettle:
/// a skeleton never settles.
Future<void> arrive(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Track detailTrack(String id, {String? name}) => Track(
      id: id,
      trackName: name ?? 'Song $id',
      artistName: 'Artist',
      albumName: 'Record',
      previewUrl: '',
      albumArtUrl: '',
      duration: const Duration(minutes: 3),
    );

AlbumDetailData albumData(List<Track> tracks, {String title = 'Record', List<DetailShelf> shelves = const []}) =>
    AlbumDetailData(title: title, artistName: 'Artist', coverUrl: '', tracks: tracks, shelves: shelves);
