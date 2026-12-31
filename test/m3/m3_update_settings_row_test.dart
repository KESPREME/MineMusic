// Material You's Settings row for a waiting update: quiet, live, and only its
// figure and line move while the download runs.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_setting_rows.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_settings_page.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/storage_usage.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/services/update/update_service.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:music_streaming_app/widgets/settings/storage_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import '../update_fakes.dart';
import 'm3_screens_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppFont.debugReset();
    StorageMeter.instance.debugReset();
    StorageMeter.debugMeasure = () async => const StorageUsage(
        downloads: 412000000, images: 86000000, other: 23000000);
  });
  tearDown(() => StorageMeter.debugMeasure = null);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the row follows the update, quietly', (tester) async {
    final svc = FakeUpdates(const UpdateState(status: UpdateStatus.upToDate));
    await pumpScreen(tester, const M3SettingsPage(),
        size: const Size(320, 4000),
        textScale: 2,
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(
              value: MockMusicProvider()),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<AccentController>(
              create: (_) => AccentController()),
          ChangeNotifierProvider<UpdateService>.value(value: svc),
        ]);
    expect(find.text('Update available'), findsNothing);

    svc.set(UpdateState(status: UpdateStatus.available, release: offered()));
    await settle(tester);
    expect(find.text('Update available'), findsOneWidget);

    svc.set(downloading(0.42));
    await settle(tester);
    expect(find.text('Downloading 42%'), findsOneWidget);

    var rows = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is M3SettingSurface ||
          element.widget is M3SettingsPage) {
        rows++;
      }
    };
    svc.set(downloading(0.9));
    await tester.pump(const Duration(milliseconds: 100));
    debugOnRebuildDirtyWidget = null;
    expect(rows, 0);
    expect(find.text('Downloading 90%'), findsOneWidget);

    svc.set(everyState()['ready']!);
    await settle(tester);
    expect(find.text('Ready to install'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
