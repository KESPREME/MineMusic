import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The walls around lib/m3: what it may not contain, and who may use it.
/// Comments do not count.
void main() {
  Iterable<File> dart(String dir) => Directory(dir)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));
  String path(File f) => f.path.replaceAll(r'\', '/');
  List<String> hits(Iterable<File> files, RegExp bad) => [
        for (final f in files)
          for (final (i, line) in f.readAsLinesSync().indexed)
            if (bad.hasMatch(line.replaceFirst(RegExp(r'//.*'), '')))
              '${path(f)}:${i + 1} ${line.trim()}',
      ];

  test('colours come from the scheme', () {
    final files = dart('lib/m3').where((f) => !path(f).contains('lib/m3/tokens/'));
    expect(
        hits(files, RegExp(r'\bColors\.(?!transparent)|\bColor\(0x|\bColor\.from(ARGB|RGBO)')),
        isEmpty);
  });

  test('no endless controllers, live blur, or curves of its own', () {
    expect(
        hits(
            dart('lib/m3'),
            RegExp(
                r'\.repeat\(|BackdropFilter|ImageFilter\.blur|MaskFilter\.blur|Curves\.(?!linear)')),
        isEmpty);
  });

  test('takes nothing from glass or the old Material You files', () {
    expect(
        hits(dart('lib/m3'),
            RegExp(r'''import .*(glass|material_you_)''')),
        isEmpty);
  });

  test('only the named files outside use lib/m3', () {
    const allowed = <String>{
      'lib/main.dart',
      // The introduction draws both themes side by side.
      'lib/presentation/welcome/welcome_look.dart',
      'lib/presentation/welcome/welcome_phones.dart',
      'lib/presentation/welcome/welcome_screen.dart',
      'lib/providers/theme_provider.dart',
      'lib/widgets/settings/items/appearance_items.dart',
      'lib/screens/settings/settings_registry.dart',
      'lib/screens/themed_now_playing_screen.dart',
      'lib/widgets/global_music_overlay.dart',
      'lib/widgets/themed_options_sheet.dart',
      'lib/widgets/themed_album_detail_screen.dart',
      'lib/widgets/themed_artist_detail_screen.dart',
      'lib/widgets/themed_playlist_detail_screen.dart',
      'lib/widgets/themed_liked_songs_screen.dart',
      'lib/widgets/playlist/open_playlist.dart',
      'lib/widgets/themed_settings_screen.dart',
      'lib/widgets/themed_extra_screens.dart',
      'lib/widgets/themed_home_screen.dart',
      'lib/widgets/themed_all_artists_screen.dart',
      'lib/widgets/themed_all_genres_screen.dart',
      'lib/widgets/themed_genre_songs_screen.dart',
      'lib/widgets/themed_recently_played_screen.dart',
      'lib/widgets/themed_trending_now_screen.dart',
      'lib/widgets/themed_library_screen.dart',
      'lib/widgets/themed_search_screen.dart',
      'lib/widgets/themed_downloaded_songs_screen.dart',
      'lib/widgets/themed_local_music_screen.dart',
      'lib/widgets/themed_user_playlist_screen.dart',
      'lib/widgets/themed_playlist_import_screen.dart',
    };
    final outside = dart('lib').where(
        (f) => !path(f).startsWith('lib/m3/') && !allowed.contains(path(f)));
    expect(hits(outside, RegExp(r'''(import|export) .*['"/]m3/''')), isEmpty);
  });
}
