// lib/widgets/settings/identity_row.dart
//
// Who the app is signed in as: the account's own picture when there is one,
// the name, one line of state. It opens the account screen.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../screens/account_screen.dart';
import '../../services/auth_service.dart';
import '../../theme/app_font.dart';
import '../home_sections.dart' show PressableScale;
import 'settings_style.dart';

/// The name and line shown for the signed-in (or signed-out) listener.
///
/// The name is never invented: it is the channel or account name Google gave.
({String name, String status, String? photo}) describeIdentity(
    AuthService auth) {
  if (!auth.isLoggedIn) {
    return (
      name: 'Sign in to YouTube Music',
      status: 'Your library, likes and recommendations',
      photo: null,
    );
  }
  final account = auth.activeAccount!;
  final channel = account.activeProfile?.name.trim() ?? '';
  final name = channel.isNotEmpty ? channel : account.displayName;
  final count = auth.accounts.length;
  return (
    name: name,
    status: count > 1
        ? '$count accounts · signed in to YouTube Music'
        : 'Signed in to YouTube Music',
    photo: account.activeProfile?.avatarUrl ?? account.bestAvatarUrl,
  );
}

class IdentityRow extends StatelessWidget {
  const IdentityRow({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final who = describeIdentity(auth);
    final accent = Theme.of(context).colorScheme.primary;

    void open() {
      HapticFeedback.lightImpact();
      AccountScreen.open(context);
    }

    return Semantics(
      container: true,
      button: true,
      label: '${who.name}, ${who.status}',
      onTap: open,
      excludeSemantics: true,
      child: PressableScale(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
          child: Row(
            children: [
              _Avatar(
                name: auth.isLoggedIn ? who.name : null,
                photo: who.photo,
                accent: accent,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      who.name,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppFont.style(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(who.status, style: SettingsStyle.detail()),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  size: 22, color: SettingsStyle.faint),
            ],
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.photo, required this.accent});

  /// Null when signed out.
  final String? name;
  final String? photo;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final initial = (name ?? '').trim();
    final Widget fallback = ColoredBox(
      color: accent.withValues(alpha: 0.2),
      child: Center(
        child: initial.isEmpty
            ? Icon(Icons.person_outline_rounded, color: accent, size: 28)
            : Text(
                initial.characters.first.toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: AppFont.style(
                    color: accent, fontSize: 23, fontWeight: FontWeight.w800),
              ),
      ),
    );
    final url = photo;
    return Container(
      width: 56,
      height: 56,
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: ClipOval(
        child: url == null || url.isEmpty
            ? fallback
            : Image(
                image: CachedNetworkImageProvider(url),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}
