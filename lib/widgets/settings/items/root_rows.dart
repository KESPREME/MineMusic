// lib/widgets/settings/items/root_rows.dart
//
// The first page draws the account, the equalizer and the transitions as
// pictures. These are the same three settings as plain rows, for search.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../screens/account_screen.dart';
import '../../../screens/equalizer_screen.dart';
import '../../../screens/song_transitions_screen.dart';
import '../../../services/auth_service.dart';
import '../../../services/equalizer_service.dart';
import '../identity_row.dart';
import '../root_tiles.dart';
import '../settings_rows.dart';

class AccountSearchRow extends StatelessWidget {
  const AccountSearchRow({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    return SettingsNavRow(
      title: 'Account',
      value: auth.isLoggedIn ? describeIdentity(auth).name : 'Signed out',
      onTap: () => AccountScreen.open(context),
    );
  }
}

class EqualizerSearchRow extends StatelessWidget {
  const EqualizerSearchRow({super.key});

  @override
  Widget build(BuildContext context) {
    final eq = EqualizerService();
    return ListenableBuilder(
      listenable: eq,
      builder: (context, _) => SettingsNavRow(
        title: 'Equalizer',
        value: equalizerState(eq),
        onTap: () => EqualizerScreen.open(context),
      ),
    );
  }
}

class TransitionsSearchRow extends StatelessWidget {
  const TransitionsSearchRow({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.read<MusicProvider>().transitionSettings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SettingsNavRow(
        title: 'Song transitions',
        value: SongTransitionsScreen.summary(settings),
        onTap: () => openSongTransitions(context),
      ),
    );
  }
}
