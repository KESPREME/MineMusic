// Backup and restore as the listener meets it, in both themes: what it says,
// that nothing changes before a choice, and that it fits a small phone with
// large text.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_backup_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/presentation/backup/backup_controller.dart';
import 'package:music_streaming_app/presentation/backup/backup_copy.dart';
import 'package:music_streaming_app/presentation/backup/backup_files.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/backup_screen.dart';
import 'package:music_streaming_app/screens/settings/settings_registry.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart';
import 'package:music_streaming_app/services/storage_usage.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/settings/storage_card.dart';
import 'package:music_streaming_app/widgets/themed_settings_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'backup_fixtures.dart';

final _data = BackupData(
  values: const {},
  createdAt: DateTime(2026, 12, 30),
  appVersion: '1.2.1',
  summary: const BackupSummary(
      playlists: 1, liked: 2, history: 3, plays: 40, settings: 5),
);

/// The service, scripted. What it really does is in backup_service_test.
class _Service extends BackupService {
  final List<Object> calls = [];
  BackupProblem? refuse;
  DateTime? since;

  @override
  Future<({String name, BuiltBackup built})> export() async => (
        name: 'mine-music-backup-2027-01-01.json',
        built: BuiltBackup(Uint8List.fromList([1, 2, 3]), _data),
      );

  @override
  Future<BackupData> read(Uint8List bytes) async {
    calls.add('read');
    final problem = refuse;
    if (problem != null) throw problem;
    return _data;
  }

  @override
  Future<void> restore(BackupData backup, RestoreMode mode,
      {required RestoreHooks hooks, bool settings = false}) async {
    calls.add((mode, settings));
    since = DateTime(2027, 1, 1);
  }

  @override
  Future<DateTime?> undoSince() async => since;

  @override
  Future<void> undo({required RestoreHooks hooks}) async {
    calls.add('undo');
    since = null;
  }
}

class _Files implements BackupFiles {
  String? saved;
  bool cancels = false;

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    if (cancels) return false;
    saved = name;
    return true;
  }

  @override
  Future<Uint8List?> pick() async =>
      cancels ? null : Uint8List.fromList([1, 2, 3]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockMusicProvider music;
  late _Service service;
  late _Files files;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    music = MockMusicProvider();
  });
  setUp(() {
    service = _Service();
    files = _Files();
    StorageMeter.instance.debugReset();
    StorageMeter.debugMeasure = () async =>
        const StorageUsage(downloads: 1, images: 1, other: 1);
  });
  tearDown(() => StorageMeter.debugMeasure = null);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  BackupController controller() {
    final c = BackupController(
        service: service, files: files, hooks: FakeHooks());
    addTearDown(c.dispose);
    return c;
  }

  Future<void> pump(
    WidgetTester tester,
    bool m3,
    Widget home, {
    Size size = const Size(360, 640),
    double textScale = 1.5,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_theme_mode':
          (m3 ? AppThemeMode.materialYou : AppThemeMode.glassmorphism).index,
    });
    final theme = ThemeProvider();
    // Material You asks the platform for the wallpaper: that takes real time.
    await tester.runAsync(theme.initialize);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
        ChangeNotifierProvider<AccentController>.value(
            value: AccentController()),
      ],
      child: MaterialApp(
        theme: m3
            ? M3Theme.build(
                scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
                black: false)
            : GlassTheme.build(AccentColors.peach),
        home: home,
      ),
    ));
    await settle(tester);
  }

  /// The page over another one, as Settings opens it.
  Future<void> open(WidgetTester tester, bool m3) async {
    final c = controller();
    await pump(
      tester,
      m3,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ThemedBackupScreen(controller: c))),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await settle(tester);
    await tester.tap(find.text(text));
    await settle(tester);
  }

  for (final m3 in [false, true]) {
    group(m3 ? 'Material You' : 'Liquid Glass', () {
      testWidgets('says what is in the file, and fits with large text',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, m3);

        expect(find.byType(m3 ? M3BackupPage : BackupScreen), findsOneWidget);
        expect(find.textContaining('Your Google sign-in is not in the file'),
            findsOneWidget);
        expect(find.text(kBackupSave), findsOneWidget);
        expect(find.text(kBackupOpen), findsOneWidget);
        expect(find.text(kBackupUndo), findsNothing);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      });

      testWidgets('saves, and says so; a cancelled picker says nothing',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, m3);

        files.cancels = true;
        await tap(tester, kBackupSave);
        expect(find.textContaining('Backup saved'), findsNothing);

        files.cancels = false;
        await tap(tester, kBackupSave);
        expect(files.saved, 'mine-music-backup-2027-01-01.json');
        expect(find.text('Backup saved.'), findsOneWidget);
        expect(
            tester
                .getSemantics(find.text('Backup saved.'))
                .flagsCollection
                .isLiveRegion,
            isTrue);
        semantics.dispose();
      });

      testWidgets('shows what is inside before anything changes; add, undo',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, m3);
        await tap(tester, kBackupOpen);

        expect(find.text('Made on 30 Dec 2026 with Mine Music 1.2.1'),
            findsOneWidget);
        for (final line in [
          '1 playlist',
          '2 liked songs',
          '3 songs in history',
          '40 plays in the listening record',
          'Your settings',
        ]) {
          expect(find.text(line), findsOneWidget);
        }
        expect(service.calls, ['read']);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        await tap(tester, kBackupAlsoSettings);
        await tap(tester, kBackupAdd);
        expect(service.calls.last, (RestoreMode.add, true));
        expect(find.text('The backup was added to what was here.'),
            findsOneWidget);

        await tap(tester, kBackupUndo);
        expect(service.calls.last, 'undo');
        expect(find.text('What was here before the restore is back.'),
            findsOneWidget);
        expect(find.text(kBackupUndo), findsNothing);
        semantics.dispose();
      });

      testWidgets('replaces', (tester) async {
        await open(tester, m3);
        await tap(tester, kBackupOpen);
        await tap(tester, kBackupReplace);

        expect(service.calls.last, (RestoreMode.replace, false));
        expect(find.text('What was here was replaced with the backup.'),
            findsOneWidget);
      });

      testWidgets('Cancel and back leave the file without restoring it',
          (tester) async {
        await open(tester, m3);
        await tap(tester, kBackupOpen);
        await tap(tester, kBackupCancel);
        expect(find.text(kBackupFound), findsNothing);

        await tap(tester, kBackupOpen);
        tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
        await settle(tester);
        expect(find.text(kBackupFound), findsNothing);
        expect(find.text(kBackupSave), findsOneWidget);
        expect(service.calls, ['read', 'read']);

        tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
        await settle(tester);
        expect(find.text('go'), findsOneWidget);
        expect(find.text(kBackupSave), findsNothing);
      });

      testWidgets('a refused file is explained in words', (tester) async {
        service.refuse = BackupProblem.newer;
        await open(tester, m3);
        await tap(tester, kBackupOpen);

        expect(find.text(BackupProblem.newer.message), findsOneWidget);
        expect(find.text(kBackupFound), findsNothing);
      });

      testWidgets('is reached from Settings, under storage', (tester) async {
        await pump(tester, m3,
            const ThemedSettingsSubPage(page: SettingsPageId.storage),
            size: const Size(412, 5000), textScale: 1);

        await tap(tester, kBackupTitle);

        expect(find.byType(m3 ? M3BackupPage : BackupScreen), findsOneWidget);
      });
    });
  }
}
