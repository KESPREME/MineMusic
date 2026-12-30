import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../screens/account_switcher_sheet.dart';
import '../../../services/auth_service.dart';
import '../../../widgets/account_button.dart' show AccountButton;
import '../../../widgets/themed_settings_screen.dart';
import '../../components/m3_press.dart';
import '../../motion/m3_spring.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';

void m3OpenSettings(BuildContext context) =>
    pushAboveShell<void>(context, const ThemedSettingsScreen());

/// The account picture. A tap opens the switcher (or Settings, signed out); a
/// swipe up or down steps through the channels.
class M3AccountButton extends StatefulWidget {
  const M3AccountButton({super.key});

  @override
  State<M3AccountButton> createState() => _M3AccountButtonState();
}

class _M3AccountButtonState extends State<M3AccountButton>
    with SingleTickerProviderStateMixin {
  late final M3Spring _lift =
      M3Spring(vsync: this, tolerance: M3Spring.pixels);
  double _dragged = 0;

  @override
  void dispose() {
    _lift.dispose();
    super.dispose();
  }

  void _drag(DragUpdateDetails details) {
    _dragged += details.primaryDelta!;
    _lift.jumpTo(_dragged.clamp(
        -AccountButton.maxOvershoot, AccountButton.maxOvershoot));
  }

  void _drop([DragEndDetails? details]) {
    final travelled = _dragged;
    _dragged = 0;
    final motion = M3Motion.of(context);
    motion.reduced
        ? _lift.jumpTo(0)
        : _lift.animateTo(0, motion.spatialFast);
    if (details == null || travelled.abs() < AccountButton.swipeThreshold) {
      return;
    }
    final auth = context.read<AuthService>();
    final next = auth.adjacentIdentity(
      forward: travelled < 0,
      accountId: auth.activeAccountId,
      profileId: auth.activeAccount?.activeProfileId,
    );
    if (next == null) return;
    M3Haptics.step();
    unawaited(auth.selectIdentity(next.$1, next.$2));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final scheme = Theme.of(context).colorScheme;
    final account = auth.activeAccount;
    final signedIn = auth.isLoggedIn;
    final name = account?.displayName ?? '';
    final url = account?.bestAvatarUrl?.trim() ?? '';
    final initial = Text(
      name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
      style: M3Type.of(context)
          .emphasized
          .titleSmall!
          .copyWith(color: scheme.onPrimaryContainer),
    );
    final face = !signedIn
        ? Icon(Icons.person_outline_rounded, color: scheme.onPrimaryContainer)
        : url.isEmpty
            ? initial
            : Image.network(url,
                width: 32,
                height: 32,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => initial);

    return GestureDetector(
      onVerticalDragUpdate: signedIn ? _drag : null,
      onVerticalDragEnd: signedIn ? _drop : null,
      onVerticalDragCancel: signedIn ? _drop : null,
      child: M3Press(
        onTap: () => signedIn
            ? AccountSwitcherSheet.show(context)
            : m3OpenSettings(context),
        semanticLabel: signedIn ? 'Account: $name' : 'Sign in',
        builder: (context, pressed, states) => ValueListenableBuilder<double>(
          valueListenable: _lift,
          builder: (context, dy, child) => Transform.translate(
              offset: Offset(0, dy), child: child),
          child: Transform.scale(
            scale: 1 - .08 * pressed,
            child: SizedBox.square(
              dimension: 32,
              child: ClipOval(
                child: ColoredBox(
                    color: scheme.primaryContainer,
                    child: Center(child: face)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
