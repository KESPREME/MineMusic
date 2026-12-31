import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_art.dart';
import 'package:music_streaming_app/m3/player/m3_album_scope.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color _red = Color(0xFFC02020);

class _Music extends MusicProvider {
  final PaletteGenerator _cover =
      PaletteGenerator.fromColors([PaletteColor(_red, 100)]);

  @override
  PaletteGenerator? get paletteGenerator => _cover;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // "Off uses the accent colour everywhere": the player and the pages of
  // albums, artists and playlists too.
  for (final (name, scope) in [
    ('the player', (Widget child) => M3AlbumScope(child: child)),
    (
      'a page with a picture',
      (Widget child) => M3CoverScope(url: '', hint: _red, child: child)
    ),
  ]) {
    testWidgets('$name leaves the picture\'s colours with dynamic colours off',
        (tester) async {
      final theme = ThemeProvider();
      final app = schemeFromSeed(const Color(0xFF2040C0), Brightness.dark);
      final music = _Music();
      late Color primary;
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<MusicProvider>.value(value: music),
        ],
        child: MaterialApp(
          theme: M3Theme.build(scheme: app, black: false),
          home: scope(Builder(builder: (context) {
            primary = Theme.of(context).colorScheme.primary;
            return const SizedBox();
          })),
        ),
      ));
      await tester.pumpAndSettle();
      expect(primary, isNot(app.primary));

      await theme.setDynamicColorEnabled(false);
      await tester.pumpAndSettle();
      expect(primary, app.primary);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
