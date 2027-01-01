import '../../models/track.dart';

/// Official lists for one market. Keep the video list as evidence even
/// when a separate songs list is available for ranking.
class HomeCharts {
  const HomeCharts({
    this.current = const [],
    this.songs = const [],
    this.videos = const [],
    this.languages = const [],
  });

  final List<Track> current;
  final List<Track> songs;
  final List<Track> videos;
  final List<List<Track>> languages;

  List<Track> get preferred => songs.isNotEmpty ? songs : videos;
  bool get isEmpty =>
      current.isEmpty && preferred.isEmpty && languages.every((l) => l.isEmpty);
}
