import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/discover_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:provider/provider.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'host.dart';

String vid(int n) => 'vid${n.toString().padLeft(8, '0')}';

Track song(int n, {String? artist}) => Track(
      id: vid(n),
      trackName: 'Title $n',
      artistName: artist ?? 'Artist $n',
      albumName: 'Album',
      previewUrl: '',
    );

HomeItem feedSong(int n) => HomeItem(
      id: vid(n),
      videoId: vid(n),
      title: 'Feed $n',
      subtitle: 'Feed artist $n',
      artworkUrl: '',
      contentType: HomeContentType.song,
    );

HomeSection shelf(String title, List<HomeItem> items) => HomeSection(
      id: 'id_$title',
      title: title,
      items: items,
      presentation: HomePresentation.artworkRail,
    );

HomeFeed feedOf(List<HomeSection> s) =>
    HomeFeed(sections: s, fetchedAt: DateTime.now(), source: 'ytm_home');

/// The provider as a page sees it, with what it asks for written down.
class PagesMusic extends MockMusicProvider {
  final List<String> log = [];
  List<Track>? lastContext;

  Track? now;
  bool sounding = false;
  bool offline = false;
  bool exhausted = false;
  bool loading = false;
  List<Track> releases = [];
  List<Track> fullTrending = [];
  List<Track> genre = [];
  Map<String, List<Track>> moodSongs = {};
  String? error;

  @override
  Track? get currentTrack => now;
  @override
  bool get isPlaying => sounding;
  @override
  bool get isOfflineMode => offline;
  @override
  bool get isHomeLoadExhausted => exhausted;
  @override
  bool get isHomeLoading => loading;
  @override
  List<Track> get newReleases => releases;
  @override
  List<Track> get fullTrendingTracks => fullTrending;
  @override
  List<Track> get genreTracks => genre;
  @override
  String? get errorMessage => error;

  void set(void Function() change) {
    change();
    notifyListeners();
  }

  @override
  Future<void> playTrack(
    Track track, {
    String? playlistId,
    List<Track>? playlistTracks,
    bool setContext = true,
    bool clearQueue = true,
    bool prefetchMetadata = true,
    bool recordHistory = true,
    bool byListener = true,
  }) async {
    log.add('play ${track.trackName}');
    lastContext = playlistTracks;
  }

  @override
  Future<void> pauseTrack() async => log.add('pause');
  @override
  Future<void> resumeTrack() async => log.add('resume');
  @override
  Future<void> refreshHomeFeed() async => log.add('refresh home');
  @override
  Future<List<Track>> fetchTrendingTracks({bool forceRefresh = false}) async {
    log.add('trending $forceRefresh');
    return fullTrending;
  }
  @override
  Future<List<Track>> fetchMoodTracks(String params, {String? genre}) async {
    log.add('mood $params');
    return moodSongs[params] ?? const [];
  }

  @override
  Future<void> fetchNewReleases({bool forceRefresh = false}) async =>
      log.add('releases $forceRefresh');

  @override
  Future<void> fetchGenreTracks(String genre,
          {bool forceRefresh = false}) async =>
      log.add('genre $genre $forceRefresh');
}

const moods = [
  DiscoverMood(title: 'Chill', params: 'chill'),
  DiscoverMood(title: 'Focus', params: 'focus'),
];

Future<List<DiscoverMood>> loadMoods() async => moods;

/// [page] on a phone, with what Home reads above the app, as in the real one,
/// so that pages opened from it find it too.
Future<void> pumpPage(
  WidgetTester tester,
  MusicProvider music,
  Widget page, {
  Size size = const Size(360, 640),
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
}) async {
  if (find.byType(MaterialApp).evaluate().isEmpty) {
    await pumpHost(tester, const SizedBox(),
        size: size, textScale: textScale, rtl: rtl, reduced: reduced);
  }
  final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicProvider>.value(value: music),
      ChangeNotifierProvider<AuthService>.value(value: AuthService()),
      ChangeNotifierProvider<HomeViewModeStore>(
          create: (_) => HomeViewModeStore()),
    ],
    child: MaterialApp(theme: app.theme, builder: app.builder, home: page),
  ));
}
