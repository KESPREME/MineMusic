import '../../models/track.dart';

/// Official lists for one market. Keep the video list as evidence even
/// when a separate songs list is available for ranking.
class HomeCharts {
  const HomeCharts({
    this.current = const [],
    this.songs = const [],
    this.videos = const [],
    this.languages = const [],
    this.manyLanguages = true,
  });

  final List<Track> current;
  final List<Track> songs;
  final List<Track> videos;
  final List<List<Track>> languages;

  /// Whether the market charts its languages apart, as India does. There, a
  /// local hit says nothing about a listener of another language.
  final bool manyLanguages;

  List<Track> get preferred => songs.isNotEmpty ? songs : videos;
  bool get isEmpty =>
      current.isEmpty && preferred.isEmpty && languages.every((l) => l.isEmpty);
}
