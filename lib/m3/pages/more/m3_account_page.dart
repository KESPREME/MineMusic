// Accounts and channels. Everything comes from AuthService, so what is shown
// is what will be sent.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/auth_models.dart';
import '../../../services/auth_service.dart';
import '../../../widgets/themed_settings_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_shaped_art.dart';
import '../../components/m3_snack.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_haptics.dart';
import '../m3_page.dart';
import 'm3_route.dart';
import 'm3_sign_in_page.dart';

/// Signed out there is nothing to manage, so it goes to sign-in.
Future<void> openM3Account(BuildContext context) {
  if (context.read<AuthService>().accounts.isEmpty) return openM3SignIn(context);
  return m3Push<void>(context, const M3AccountPage());
}

String _name(GoogleAccountSession account) {
  final name = account.name.trim();
  if (name.isNotEmpty) return name;
  final email = account.email.trim();
  if (email.isNotEmpty) return email.split('@').first;
  final active = account.activeProfile?.name.trim() ?? '';
  return active.isNotEmpty ? active : 'YouTube account';
}

Widget _avatar(String? url, {double size = 40}) => M3ShapedArt(
      image: url == null || url.trim().isEmpty
          ? null
          : m3CoverProvider(url.trim()),
      shape: M3Shapes.circle,
      size: size,
    );

Future<void> _remove(BuildContext context, AuthService auth,
    GoogleAccountSession account) async {
  final yes = await m3Confirm(
    context,
    title: 'Remove this account?',
    message: 'Its saved session and cached recommendations are deleted from '
        'this device. You can add ${_name(account)} again later.',
    action: 'Remove',
  );
  if (!yes) return;
  await auth.removeAccount(account.accountId);
  if (context.mounted) showM3Snack(context, message: 'Account removed');
}

class M3AccountPage extends StatelessWidget {
  const M3AccountPage({super.key});

  Future<void> _signOut(BuildContext context, AuthService auth) async {
    final only = auth.accounts.length <= 1;
    final yes = await m3Confirm(
      context,
      title: only ? 'Sign out?' : 'Sign out of all accounts?',
      message: only
          ? 'Your saved session is deleted from this device and Home goes '
              'back to the anonymous feed.'
          : 'All ${auth.accounts.length} saved sessions are deleted from this '
              'device.',
      action: 'Sign out',
    );
    if (!yes) return;
    await auth.logout();
    if (context.mounted) showM3Snack(context, message: 'Signed out');
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final accounts = auth.accounts;
    if (accounts.isEmpty) {
      return M3Page(
        title: 'Account',
        slivers: [
          SliverToBoxAdapter(
            child: M3Empty(
              icon: Icons.person_outline_rounded,
              title: 'Not signed in',
              message:
                  'Sign in to get your own picks, library and listening history.',
              actionLabel: 'Sign in',
              onAction: () => openM3SignIn(context),
            ),
          ),
        ],
      );
    }
    return M3Page(
      title: 'Account',
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final account in accounts)
                M3SheetGroup(
                  key: ValueKey(account.accountId),
                  children: [
                    _accountRow(context, auth, account),
                    // Channels only once there is a choice to make.
                    if (account.profiles.length > 1)
                      for (final profile in account.profiles)
                        _channelRow(auth, account, profile),
                  ],
                ),
              M3SheetGroup(children: [
                M3SheetRow(
                  icon: Icons.add_rounded,
                  label: 'Add another account',
                  subtitle: 'Switch between Google accounts without losing '
                      'this one',
                  onTap: () => openM3SignIn(context, addAnotherAccount: true),
                ),
              ]),
              Center(
                child: M3Button(
                  label: accounts.length <= 1
                      ? 'Sign out'
                      : 'Sign out of all accounts',
                  icon: Icons.logout_rounded,
                  variant: M3ButtonVariant.outlined,
                  onPressed: () => _signOut(context, auth),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ],
    );
  }

  Widget _accountRow(BuildContext context, AuthService auth,
      GoogleAccountSession account) {
    final active = auth.activeAccount?.accountId == account.accountId;
    return M3SheetRow(
      leading: _avatar(account.bestAvatarUrl),
      label: _name(account),
      subtitle: active ? 'Active account' : account.email,
      active: active,
      trailing: M3IconButton(
        icon: Icons.close_rounded,
        semanticLabel: 'Remove account',
        onPressed: () => _remove(context, auth, account),
      ),
    );
  }

  Widget _channelRow(AuthService auth, GoogleAccountSession account,
      YouTubeProfile profile) {
    final selected = auth.activeAccount?.accountId == account.accountId &&
        (account.activeProfileId == null ||
            account.activeProfileId == profile.profileId);
    return M3SheetRow(
      icon: profile.isBrandAccount
          ? Icons.business_rounded
          : Icons.person_rounded,
      label: profile.name.trim().isEmpty ? 'Channel' : profile.name.trim(),
      subtitle: profile.subtitle,
      selected: selected,
      trailing: selected ? const Icon(Icons.check_rounded) : null,
      onTap: () {
        M3Haptics.tap();
        auth.selectIdentity(account.accountId, profile.profileId);
      },
    );
  }
}

/// The quick switch, opened from the avatar.
/// With [onLeave], a row that goes to a page hands the way there to the caller,
/// which has its own sheet to close first.
Future<void> openM3AccountSwitcher(BuildContext context,
        {void Function(VoidCallback go)? onLeave}) =>
    openM3Sheet<void>(
      context,
      label: 'Switch account',
      builder: (_, scroll) => _Switcher(scroll, context, onLeave),
    );

class _Switcher extends StatefulWidget {
  const _Switcher(this.scroll, this.host, this.onLeave);

  final void Function(VoidCallback go)? onLeave;

  final ScrollController scroll;

  /// Still there once the sheet has gone.
  final BuildContext host;

  @override
  State<_Switcher> createState() => _SwitcherState();
}

class _SwitcherState extends State<_Switcher> {
  /// In manage mode a row tap removes that account.
  bool _managing = false;

  /// Channels that can be acted as, or the account itself.
  List<YouTubeProfile> _rows(GoogleAccountSession account) {
    final usable = account.profiles.where((p) => p.hasRealIdentity).toList();
    if (usable.isNotEmpty) return usable;
    final active = account.activeProfile;
    if (active != null) return [active];
    return [
      YouTubeProfile(
        profileId: 'page_${account.accountId}',
        name: account.displayName,
        handle: account.email,
        avatarUrl: account.avatarUrl,
      ),
    ];
  }

  void _leave(void Function(BuildContext host) then) {
    final host = widget.host;
    void go() {
      if (host.mounted) then(host);
    }

    final onLeave = widget.onLeave;
    onLeave?.call(go);
    Navigator.of(context).pop();
    if (onLeave == null) go();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    return M3SheetScroll(
      controller: widget.scroll,
      children: [
        M3SheetHeading(
          _managing ? 'Manage accounts' : 'Switch account',
          trailing: _managing
              ? M3Button(
                  label: 'Done',
                  variant: M3ButtonVariant.text,
                  onPressed: () => setState(() => _managing = false),
                )
              : null,
        ),
        for (final account in auth.accounts)
          M3SheetGroup(
            key: ValueKey(account.accountId),
            children: [
              for (final profile in _rows(account))
                _row(auth, account, profile),
            ],
          ),
        M3SheetGroup(children: [
          M3SheetRow(
            icon: Icons.add_rounded,
            label: 'Add account',
            onTap: () => _leave(
                (host) => openM3SignIn(host, addAnotherAccount: true)),
          ),
          M3SheetRow(
            icon: Icons.manage_accounts_rounded,
            label: 'Manage accounts',
            active: _managing,
            onTap: () => setState(() => _managing = !_managing),
          ),
          M3SheetRow(
            icon: Icons.settings_rounded,
            label: 'Settings',
            onTap: () => _leave(
                (host) => m3Push(host, const ThemedSettingsScreen())),
          ),
        ]),
      ],
    );
  }

  Widget _row(AuthService auth, GoogleAccountSession account,
      YouTubeProfile profile) {
    final selected = auth.activeAccountId == account.accountId &&
        account.activeProfile?.profileId == profile.profileId;
    return M3SheetRow(
      leading: _avatar(profile.avatarUrl ??
          (account.activeProfile?.profileId == profile.profileId
              ? account.avatarUrl
              : null)),
      label: profile.name.trim().isEmpty ? 'Channel' : profile.name.trim(),
      subtitle: profile.subtitle,
      active: selected && !_managing,
      trailing: _managing
          ? const Text('Sign out')
          : selected
              ? const Icon(Icons.check_rounded)
              : null,
      onTap: () {
        M3Haptics.tap();
        if (_managing) {
          _remove(context, auth, account);
          return;
        }
        Navigator.of(context).pop();
        auth.selectIdentity(account.accountId, profile.profileId);
      },
    );
  }
}
