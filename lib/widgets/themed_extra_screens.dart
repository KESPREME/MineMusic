// The screens glass serves to both themes, opened in the look in use.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/navigation/root_navigator.dart';
import '../m3/pages/more/m3_account_page.dart';
import '../m3/pages/more/m3_equalizer_page.dart';
import '../m3/pages/more/m3_replay_page.dart';
import '../m3/pages/more/m3_replay_story_page.dart';
import '../m3/pages/more/m3_route.dart';
import '../m3/pages/more/m3_sign_in_page.dart';
import '../m3/pages/more/m3_song_code_dialog.dart';
import '../m3/pages/more/m3_transitions_page.dart';
import '../m3/pages/more/m3_update_page.dart';
import '../m3/sheets/m3_update_sheets.dart';
import '../models/track.dart';
import '../presentation/explore/explore_top_pill.dart' show SongCodeDialog;
import '../providers/theme_provider.dart';
import '../screens/account_screen.dart';
import '../screens/account_switcher_sheet.dart';
import '../screens/equalizer_screen.dart';
import '../screens/login_screen.dart';
import '../screens/replay_screen.dart';
import '../screens/replay_story_screen.dart';
import '../screens/software_update_screen.dart';
import '../screens/song_transitions_screen.dart';
import '../services/replay/replay_summary.dart';
import '../services/transition/transition_settings.dart';
import '../services/update/update_service.dart';
import 'update/update_sheets.dart';

/// Whether Material You is chosen. A tree with no theme provider is glass.
bool isM3Theme(BuildContext context) {
  try {
    return context.select<ThemeProvider, bool>((t) => t.isMaterialYou);
  } catch (_) {
    // Outside build, or no provider above.
    try {
      return context.read<ThemeProvider>().isMaterialYou;
    } on ProviderNotFoundException {
      return false;
    }
  }
}

bool _m3(BuildContext context) {
  try {
    return context.read<ThemeProvider>().isMaterialYou;
  } on ProviderNotFoundException {
    return false;
  }
}

abstract final class ThemedEqualizerScreen {
  static Future<void> open(BuildContext context) => _m3(context)
      ? m3Push<void>(context, const M3EqualizerPage())
      : EqualizerScreen.open(context);
}

abstract final class ThemedSongTransitionsScreen {
  static Future<void> open(BuildContext context,
          {TransitionSettings? settings}) =>
      _m3(context)
          ? m3Push<void>(context, M3TransitionsPage(settings: settings))
          : Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (_) => SongTransitionsScreen(settings: settings)));
}

abstract final class ThemedSoftwareUpdateScreen {
  static Future<void> open(BuildContext context) => _m3(context)
      ? pushAboveShell<void>(context, const M3UpdatePage())
      : SoftwareUpdateScreen.open(context);
}

/// The update prompt and the what's new sheet.
abstract final class ThemedUpdateSheets {
  static Future<void> prompt(BuildContext context, UpdateService service) =>
      _m3(context)
          ? openM3UpdatePrompt(context, service)
          : showGlassUpdatePrompt(context, service);

  static Future<void> whatsNew(BuildContext context, UpdateService service) =>
      _m3(context)
          ? openM3WhatsNew(context, service)
          : showGlassWhatsNew(context, service);
}

abstract final class ThemedAccountScreen {
  static Future<void> open(BuildContext context) =>
      _m3(context) ? openM3Account(context) : AccountScreen.open(context);
}

abstract final class ThemedAccountSwitcher {
  static Future<void> show(BuildContext context) => _m3(context)
      ? openM3AccountSwitcher(context)
      : AccountSwitcherSheet.show(context);
}

abstract final class ThemedLoginScreen {
  static Future<String?> open(BuildContext context,
          {bool addAnotherAccount = false}) =>
      _m3(context)
          ? openM3SignIn(context, addAnotherAccount: addAnotherAccount)
          : LoginScreen.open(context, addAnotherAccount: addAnotherAccount);
}

abstract final class ThemedReplayScreen {
  /// [year] picks a year; [story] plays it over the page.
  static Future<void> open(BuildContext context,
      {int? year, ReplaySummary? story}) {
    final m3 = _m3(context);
    final page = m3
        ? m3Push<void>(context, M3ReplayPage(initialYear: year))
        : ReplayScreen.open(context, year: year);
    if (story != null) {
      m3
          ? openM3ReplayStory(context, story)
          : ReplayStoryScreen.open(context, story);
    }
    return page;
  }
}

abstract final class ThemedSongCodeDialog {
  static Future<void> show(BuildContext context, Track track) => _m3(context)
      ? openM3SongCode(context, track)
      : showDialog<void>(
          context: context,
          builder: (_) => Material(
            type: MaterialType.transparency,
            child: SongCodeDialog(
                track: track,
                accent: Theme.of(context).colorScheme.primary),
          ),
        );
}
