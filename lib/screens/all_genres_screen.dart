import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/music_provider.dart';
import '../widgets/home_sections.dart' show EditorialMoodTile;
import '../widgets/themed_genre_songs_screen.dart';

class AllGenresScreen extends StatelessWidget {
  const AllGenresScreen({super.key});

  // Shared genre catalog for both themes.
  static final List<Map<String, dynamic>> genres = [
    {'name': 'Pop', 'color': Colors.pinkAccent, 'icon': Icons.music_note},
    {'name': 'Rock', 'color': Colors.lightBlueAccent, 'icon': Icons.album},
    {'name': 'Hip-Hop', 'color': Colors.tealAccent, 'icon': Icons.mic_external_on},
    {'name': 'Electronic', 'color': Colors.cyanAccent, 'icon': Icons.headphones},
    {'name': 'Indie', 'color': Colors.limeAccent, 'icon': Icons.flare},
    {'name': 'R&B', 'color': Colors.brown, 'icon': Icons.person_search_rounded},
    {'name': 'Latin', 'color': Colors.deepOrangeAccent, 'icon': Icons.local_fire_department},
    {'name': 'K-Pop', 'color': Colors.purpleAccent, 'icon': Icons.auto_awesome},
    {'name': 'Jazz', 'color': Colors.orangeAccent, 'icon': Icons.speaker},
    {'name': 'Classical', 'color': Colors.deepPurpleAccent, 'icon': Icons.piano},
    {'name': 'Hindi', 'color': Colors.amber, 'icon': Icons.graphic_eq},
    {'name': 'Punjabi', 'color': Colors.teal, 'icon': Icons.music_video},
    {'name': 'Metal', 'color': Colors.blueGrey, 'icon': Icons.bolt},
    {'name': 'Folk', 'color': Colors.green, 'icon': Icons.eco},
    {'name': 'Blues', 'color': Colors.indigo, 'icon': Icons.nightlife},
    {'name': 'Reggae', 'color': Colors.red, 'icon': Icons.beach_access},
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);
    final cardHeight = EditorialMoodTile.cardHeight(context, base: 108);

    return Scaffold(
      appBar: AppBar(
        title: Text('All Genres', style: theme.textTheme.headlineSmall),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth > 600 ? 3 : 2;
          return GridView.builder(
            padding: const EdgeInsets.all(16.0),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: cardHeight,
            ),
            itemCount: genres.length,
            itemBuilder: (context, index) {
              final genre = genres[index];
              final genreName = genre['name'] as String;
              return EditorialMoodTile(
                label: genreName,
                height: cardHeight,
                onTap: () async {
                  await musicProvider.fetchGenreTracks(genreName);
                  if (context.mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) =>
                            ThemedGenreSongsScreen(genre: genreName),
                      ),
                    );
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}
