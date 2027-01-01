// What the running app does around a restore: holds its writers, then has each
// provider and service read its stored values again. Nothing here stops or
// restarts the song.
//
// A new service that keeps a backed-up value in memory reads it again here.

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/accent_controller.dart';
import '../../providers/lyrics_hiding.dart';
import '../../providers/mini_player_visibility.dart';
import '../../providers/music_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/backup/backup_service.dart';
import '../../services/backup/restore_signal.dart';
import '../../services/equalizer_service.dart';
import '../../services/lock_screen/lock_screen_settings.dart';
import '../../services/moments/moments_controller.dart';
import '../../services/replay/replay_archive.dart';
import '../../services/session/session_store.dart';
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../widgets/update/update_actions.dart' show maybeUpdateService;
import '../home/home_view_mode.dart';

class AppRestoreHooks implements RestoreHooks {
  /// Takes what it needs from [context] now: the page may be gone by the time
  /// the restore is through.
  AppRestoreHooks(BuildContext context)
      : _music = context.read<MusicProvider>(),
        _theme = context.read<ThemeProvider>(),
        _accent = context.read<AccentController>(),
        _homeViews = _maybe<HomeViewModeStore>(context),
        _updates = maybeUpdateService(context);

  final MusicProvider _music;
  final ThemeProvider _theme;
  final AccentController _accent;
  final HomeViewModeStore? _homeViews;
  final UpdateService? _updates;

  static T? _maybe<T>(BuildContext context) {
    try {
      return Provider.of<T>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  Future<void> hold() async {
    await _music.holdStoredData();
    EqualizerService().holdForRestore();
  }

  @override
  Future<void> reload() async {
    // One that fails must not keep the others from reading.
    Future<void> step(Future<void> Function() read) async {
      try {
        await read();
      } catch (e) {
        debugPrint('AppRestoreHooks: a reload failed: $e');
      }
    }

    await step(_music.reloadStoredData);
    await step(_accent.reload);
    await step(_theme.reload);
    await step(() async => _homeViews?.reload());
    await step(LyricsHiding.instance.load);
    await step(MiniPlayerVisibility.instance.load);
    await step(SessionStore.instance.preload);
    await step(LockScreenSettings.instance.reload);
    await step(EqualizerService().reloadAfterRestore);
    await step(() async {
      // Which year is ready was found in the totals this restore replaced.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(ReplayArchive.readyKey);
      await MomentsController.instance.load();
    });
    await step(() async {
      final updates = _updates;
      if (updates == null) return;
      final prefs = await SharedPreferences.getInstance();
      await updates
          .setAutoCheck(prefs.getBool(UpdatePrefs.autoCheck) ?? true);
      await updates.setChannel(
          UpdateChannel.parse(prefs.getString(UpdatePrefs.channel)));
    });
    restoredData.value++;
  }
}
