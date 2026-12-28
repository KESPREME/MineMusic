import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../screens/all_genres_screen.dart';
import '../theme/app_font.dart';
import 'jelly_press.dart';

/// What Search shows before anything is typed: somewhere to go, built only from
/// pages and searches the app already has.
///
/// Flat painted tiles, no glass and no shadow: they scroll, and the header's
/// lenses above them need something to refract.
class SearchBrowseGrid extends StatelessWidget {
  const SearchBrowseGrid({
    super.key,
    required this.onTrending,
    required this.onTopArtists,
    required this.onGenre,
  });

  final VoidCallback onTrending;
  final VoidCallback onTopArtists;

  /// Receives the search to run for the tapped genre.
  final ValueChanged<String> onGenre;

  static String queryFor(String genre) => '$genre music';

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      _BrowseTile(
        label: 'Trending now',
        icon: Icons.trending_up_rounded,
        color: Colors.deepOrangeAccent,
        onTap: onTrending,
      ),
      _BrowseTile(
        label: 'Top artists',
        icon: Icons.people_alt_rounded,
        color: Colors.purpleAccent,
        onTap: onTopArtists,
      ),
      for (final genre in AllGenresScreen.genres)
        _BrowseTile(
          label: genre['name'] as String,
          icon: genre['icon'] as IconData,
          color: genre['color'] as Color,
          onTap: () => onGenre(queryFor(genre['name'] as String)),
        ),
    ];

    // Rows rather than a nested GridView: the whole start page is one scroll.
    final height = 76.0 * math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
            child: Semantics(
              header: true,
              child: Text(
                'Browse',
                style: AppFont.style(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
          ),
          for (var i = 0; i < tiles.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SizedBox(
                height: height,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: tiles[i]),
                    const SizedBox(width: 12),
                    Expanded(
                      child: i + 1 < tiles.length
                          ? tiles[i + 1]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BrowseTile extends StatelessWidget {
  const _BrowseTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Darkened far enough that white holds 4.5:1 on the lightest of these
    // (lime), so every tile reads the same way.
    final top = Color.lerp(color, Colors.black, 0.55)!;
    final bottom = Color.lerp(color, Colors.black, 0.76)!;
    return Semantics(
      button: true,
      child: JellyPress(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [top, bottom],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                top: 10,
                right: 10,
                child: Icon(icon, size: 24, color: Colors.white.withValues(alpha: 0.55)),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 12,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 15.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
