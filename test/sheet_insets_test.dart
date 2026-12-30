import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/artist_picker_sheet.dart';
import 'package:music_streaming_app/widgets/audio_output_sheet.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';
import 'package:music_streaming_app/widgets/library/library_filter_bar.dart';
import 'package:music_streaming_app/widgets/playlist/add_songs_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/add_to_playlist_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/playlist_edit_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/playlist_options_sheet.dart';
import 'package:music_streaming_app/widgets/settings/font_picker_sheet.dart';
import 'package:music_streaming_app/widgets/settings/settings_sheet.dart';
import 'package:music_streaming_app/widgets/song_sheet_plan.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device bug: a sheet opened inside the shell could not be used to its end.
/// The shell's `Scaffold(extendBody: true)` tells everything in its body that
/// the bottom padding is as tall as the nav bar and pill, which have stepped
/// aside while the sheet is open. A sheet that padded itself by that was cut
/// off (rows painted outside their box take no taps) or ended in a hole.
///
/// The host here is the shell's shape: that Scaffold, a nested Navigator, a tall
/// bottom bar that steps aside, and a phone with a status bar and system
/// buttons.
Track _t(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: 'Record',
      albumArtUrl: '',
      previewUrl: '',
    );

class _P extends MusicProvider {
  final log = <String>[];
  List<Track> liked = const [];

  @override
  List<Track> get likedSongs => liked;

  @override
  Future<void> shuffleAndPlay(List<Track> tracks) async => log.add('shuffle');

  @override
  Future<void> downloadTracks(List<Track> tracks, {bool skipDownloaded = true}) async =>
      log.add('download ${tracks.length}');

  @override
  Future<int> addTracksToPlaylist(String playlistId, List<Track> tracks) async {
    log.add('add ${tracks.map((t) => t.id).join(',')}');
    return super.addTracksToPlaylist(playlistId, tracks);
  }

  @override
  Future<void> removeTrackFromPlaylist(String playlistId, String trackId) async => log.add('remove $trackId');

  @override
  void setSleepTimer(int minutes) => log.add('sleep $minutes');
}

class _Shape {
  const _Shape(this.size, this.textScale, this.bar);
  final Size size;
  final double textScale;

  /// The system's bottom inset: a gesture bar (24) or three buttons (48).
  final double bar;

  @override
  String toString() => '${size.width.toInt()}x${size.height.toInt()}, text $textScale, system bar ${bar.toInt()}';
}

const _statusBar = 24.0;

const _shapes = [
  _Shape(Size(360, 640), 1.0, 48),
  _Shape(Size(360, 640), 1.3, 24),
  _Shape(Size(360, 792), 1.0, 24),
  _Shape(Size(360, 792), 1.3, 48),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _P p;
  late ThemeProvider themes;
  late AudioOutputService audio;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
    };
    p = _P();
    themes = ThemeProvider();
    audio = AudioOutputService();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    ModalRouteTracker.debugReset();
    p.log.clear();
    p.liked = const [];
    for (final pl in List<Playlist>.of(p.userPlaylists)) {
      p.deletePlaylistWithUndo(pl.id);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// The shell, and a tab page inside it whose one button runs [open].
  Future<void> openFrom(WidgetTester tester, _Shape shape, void Function(BuildContext) open) async {
    const dpr = 3.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = shape.size * dpr;
    final insets = FakeViewPadding(top: _statusBar * dpr, bottom: shape.bar * dpr);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider<AudioOutputService>.value(value: audio),
      ],
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(shape.textScale)),
          child: child!,
        ),
        home: Scaffold(
          extendBody: true,
          body: Navigator(
            observers: [ModalRouteTracker.shell],
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: TextButton(onPressed: () => open(context), child: const Text('open')),
                  ),
                ),
              ),
            ),
          ),
          bottomNavigationBar: const SafeArea(
            top: false,
            child: StepAsideForModals(child: SizedBox(height: 140, width: double.infinity)),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  /// Brings [row] into view and checks a finger can reach it: hit by a tap,
  /// above the system bar, and with no empty band under the sheet's last row
  /// (where the shell's nav bar would have been).
  Future<void> reach(WidgetTester tester, _Shape shape, Finder row, {double slackBelow = 72}) async {
    expect(row, findsOneWidget);
    await Scrollable.ensureVisible(tester.element(row), alignment: 1.0);
    await settle(tester);
    final rect = tester.getRect(row);
    expect(rect.bottom, lessThanOrEqualTo(shape.size.height - shape.bar + 0.5), reason: 'under the system bar');
    expect(rect.top, greaterThanOrEqualTo(_statusBar), reason: 'under the status bar');
    expect(row.hitTestable(), findsOneWidget, reason: 'cannot be tapped');
    expect(shape.size.height - shape.bar - rect.bottom, lessThanOrEqualTo(slackBelow),
        reason: 'a hole under the last row: the sheet is padded for a nav bar that stepped aside');
  }

  Future<void> tapLast(WidgetTester tester, _Shape shape, Finder row, {double slackBelow = 72}) async {
    await reach(tester, shape, row, slackBelow: slackBelow);
    await tester.tap(row);
    await settle(tester);
    expect(tester.takeException(), isNull);
  }

  for (final shape in _shapes) {
    group('$shape:', () {
      testWidgets('a collection sheet, however long', (tester) async {
        var ran = 0;
        await openFrom(
          tester,
          shape,
          (context) => showCollectionSheet<void>(
            context,
            (sheet) => [
              Text('Menu', style: CollectionStyle.title(18)),
              const SizedBox(height: 6),
              for (var i = 1; i <= 12; i++)
                SheetRow(icon: Icons.star, label: 'Row $i', onTap: () => ran = i),
            ],
          ),
        );

        await tapLast(tester, shape, find.widgetWithText(SheetRow, 'Row 12'));

        expect(ran, 12);
      });

      testWidgets('the menu of your own playlist: Delete playlist', (tester) async {
        final pl = (await p.createPlaylistWith(name: 'Mine', tracks: [_t('a')]))!;
        await openFrom(tester, shape, (context) => showUserPlaylistSheet(context, pl));

        await tapLast(tester, shape, find.widgetWithText(ListTile, 'Delete playlist'));

        expect(p.playlistById(pl.id), isNull);
      });

      testWidgets('a song sheet inside a playlist: Remove from Playlist', (tester) async {
        await openFrom(
          tester,
          shape,
          (context) => GlassOptionsSheet.show(context, track: _t('a'), playlistId: 'pl', origin: SongSheetOrigin.playlist),
        );

        await tapLast(tester, shape, find.text('Remove from Playlist'));

        expect(p.log, ['remove a']);
      });

      testWidgets('the sleep timer: Turn Off', (tester) async {
        await openFrom(
          tester,
          shape,
          (context) => GlassOptionsSheet.show(context, track: _t('a'), origin: SongSheetOrigin.queue),
        );
        await tapLast(tester, shape, find.text('Sleep Timer'));

        await tapLast(tester, shape, find.widgetWithText(ListTile, 'Turn Off'));

        expect(p.log, ['sleep -1']);
      });

      testWidgets('a YouTube Music playlist: Shuffle Play', (tester) async {
        await openFrom(
          tester,
          shape,
          (context) => GlassPlaylistOptionsSheet.show(context, playlistName: 'Mix', tracks: [_t('a'), _t('b')]),
        );

        await tapLast(tester, shape, find.widgetWithText(ListTile, 'Shuffle Play'));

        expect(p.log, ['shuffle']);
      });

      testWidgets('its Select to Download sheet: the Download button', (tester) async {
        await openFrom(
          tester,
          shape,
          (context) => GlassPlaylistOptionsSheet.show(context, playlistName: 'Mix', tracks: [_t('a'), _t('b')]),
        );
        await tester.tap(find.text('Select to Download'));
        await settle(tester);
        await tester.tap(find.text('Select All'));
        await settle(tester);

        await tapLast(tester, shape, find.widgetWithText(ElevatedButton, 'Download 2 Tracks'));

        expect(p.log, ['download 2']);
      });

      testWidgets('a Settings sheet: its last button', (tester) async {
        var ran = false;
        await openFrom(
          tester,
          shape,
          (context) => showSettingsSheet<void>(
            context,
            builder: (_) => Column(children: [
              const SizedBox(height: 300),
              TextButton(onPressed: () => ran = true, child: const Text('Apply')),
            ]),
          ),
        );

        await tapLast(tester, shape, find.widgetWithText(TextButton, 'Apply'));

        expect(ran, isTrue);
      });

      testWidgets('Add to playlist: the button under the list', (tester) async {
        for (var i = 1; i <= 8; i++) {
          await p.createPlaylistWith(name: 'List $i');
        }
        await openFrom(tester, shape, (context) => showAddToPlaylistSheet(context, [_t('z')]));
        await tester.tap(find.text('List 8'));
        await settle(tester);

        await tapLast(tester, shape, find.text('Add to List 8'));

        expect(p.log, ['add z']);
      });

      testWidgets('Add songs: the last song of a long list', (tester) async {
        final pl = (await p.createPlaylistWith(name: 'Mine'))!;
        p.liked = [for (var i = 1; i <= 20; i++) _t('s$i')];
        await openFrom(tester, shape, (context) => showAddSongsSheet(context, pl.id));
        await tester.tap(find.text('Liked'));
        await settle(tester);
        await tester.scrollUntilVisible(find.text('Song s20'), 200, scrollable: find.byType(Scrollable).last);
        await settle(tester);

        await tapLast(tester, shape, find.text('Song s20'), slackBelow: 90);

        expect(p.log, ['add s20']);
      });

      testWidgets('the cover chooser of the playlist editor: Remove image', (tester) async {
        final pl = (await p.createPlaylistWith(name: 'Mine', tracks: [_t('a')], imageUrl: 'https://example.com/a.jpg'))!;
        await openFrom(tester, shape, (context) => showPlaylistEditSheet(context, existing: pl));
        await tester.ensureVisible(find.text('Change image'));
        await settle(tester);
        await tester.tap(find.text('Change image'));
        await settle(tester);

        await tapLast(tester, shape, find.widgetWithText(SheetRow, 'Remove image'));

        expect(find.widgetWithText(SheetRow, 'Remove image'), findsNothing);
      });

      testWidgets('the artist picker: the last artist', (tester) async {
        await openFrom(
          tester,
          shape,
          (context) => ArtistPickerSheet.showIfNeeded(context, p, 'Ann, Bo, Cy, Di, Ed, Flo, Gus, Hal'),
        );

        await reach(tester, shape, find.widgetWithText(ListTile, 'Hal'));
      });

      testWidgets('audio output: the last output', (tester) async {
        audio.outputs = [
          for (var i = 1; i <= 7; i++)
            AudioOutputDevice(id: i, kind: 'bluetooth', name: 'Device $i', isActive: i == 7),
        ];
        await openFrom(tester, shape, (context) => AudioOutputSheet.show(context));

        await tapLast(tester, shape, find.text('Device 7'), slackBelow: 200);

        expect(find.text('Device 7'), findsNothing, reason: 'the sheet closed: the row was tapped');
      });

      testWidgets('the Library sort sheet: the last order', (tester) async {
        LibrarySortOption? chosen;
        await openFrom(
          tester,
          shape,
          (context) => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: LibraryFilterBar(
                selectedCategory: 'All',
                onCategorySelected: (_) {},
                currentSort: LibrarySortOption.values.first,
                onSortChanged: (s) => chosen = s,
              ),
            ),
          )),
        );
        await tester.tap(find.bySemanticsLabel('Sort library items'));
        await settle(tester);

        await tapLast(tester, shape, find.widgetWithText(ListTile, LibrarySortOption.values.last.label));

        expect(chosen, LibrarySortOption.values.last);
      });

      testWidgets('the font picker: the last family', (tester) async {
        await openFrom(tester, shape, (context) => FontPickerSheet.show(context));
        final last = find.byKey(ValueKey('font_${AppFont.families.last.name}'));
        await tester.scrollUntilVisible(last, 200, scrollable: find.byType(Scrollable).last);
        await settle(tester);

        await reach(tester, shape, last);
      });
    });
  }

  testWidgets('with the keyboard up a sheet sits on it, with no second inset', (tester) async {
    const shape = _Shape(Size(360, 792), 1.0, 48);
    const keyboard = 300.0;
    await openFrom(
      tester,
      shape,
      (context) => showSettingsSheet<void>(
        context,
        builder: (_) => TextButton(onPressed: () {}, child: const Text('Apply')),
      ),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard * 3);
    tester.view.padding = const FakeViewPadding(top: _statusBar * 3);
    await settle(tester);

    final bottom = tester.getRect(find.widgetWithText(TextButton, 'Apply')).bottom;

    expect(bottom, lessThanOrEqualTo(shape.size.height - keyboard));
    expect(shape.size.height - keyboard - bottom, lessThanOrEqualTo(24));
  });

  testWidgets('a sheet of the shell sits on the system bar, not on the nav bar that left', (tester) async {
    const shape = _Shape(Size(360, 792), 1.0, 48);
    double? shellViewPadding;
    await openFrom(tester, shape, (context) {
      shellViewPadding = MediaQuery.viewPaddingOf(context).bottom;
      showCollectionSheet<void>(context, (sheet) => [SheetRow(icon: Icons.star, label: 'Only', onTap: () {})]);
    });

    // Why a sheet cannot ask MediaQuery: a Scaffold with a bottom bar takes the
    // bottom view padding away from its body.
    expect(shellViewPadding, 0);
    await reach(tester, shape, find.widgetWithText(SheetRow, 'Only'), slackBelow: 24);
  });
}
