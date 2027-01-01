import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../tokens/m3_type.dart';
import '../../tokens/m3_corners.dart';
import '../../../services/backup/restore_signal.dart';

/// The wait for a page with nothing to show yet.
class M3Wait extends StatelessWidget {
  const M3Wait({super.key});

  @override
  Widget build(BuildContext context) => const SliverFillRemaining(
        hasScrollBody: false,
        child: M3LoadingGate(loading: true, child: SizedBox.shrink()),
      );
}

/// A quiet card with a line or two and one button, such as sign in.
class M3NoticeCard extends StatelessWidget {
  const M3NoticeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(M3Corners.extraLarge),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: type.emphasized.titleMedium!
                                .copyWith(color: scheme.onSurface)),
                        Text(message,
                            style: type.baseline.bodyMedium!
                                .copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(alignment: AlignmentDirectional.centerEnd, child: action),
            ],
          ),
        ),
      ),
    );
  }
}

/// Remembered once the sign in row has been put away.
const String kM3SignInDismissedPref = 'm3_home_sign_in_dismissed';

/// The way to sign in as one row, which can be put away for good. Settings and
/// the account button keep leading there.
class M3SignInRow extends StatefulWidget {
  const M3SignInRow({super.key, required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  State<M3SignInRow> createState() => _M3SignInRowState();
}

class _M3SignInRowState extends State<M3SignInRow> {
  /// Null until read: a row put away must not show for a moment.
  bool? _dismissed;

  /// Also after a restore from a backup.
  void _readStored() {
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() =>
            _dismissed = p.getBool(kM3SignInDismissedPref) ?? false);
      }
    }).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    _readStored();
    restoredData.addListener(_readStored);
  }

  @override
  void dispose() {
    restoredData.removeListener(_readStored);
    super.dispose();
  }

  void _dismiss() {
    setState(() => _dismissed = true);
    SharedPreferences.getInstance()
        .then((p) => p.setBool(kM3SignInDismissedPref, true))
        .catchError((_) => false);
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed != false) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: DecoratedBox(
        key: const ValueKey('sign_in_row'),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(M3Corners.largeIncreased),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.account_circle_rounded, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Your YouTube Music',
                    style: type.emphasized.titleSmall!
                        .copyWith(color: scheme.onSurface)),
              ),
              M3Button(
                label: 'Sign in',
                variant: M3ButtonVariant.text,
                onPressed: widget.onSignIn,
              ),
              M3IconButton(
                icon: Icons.close_rounded,
                semanticLabel: 'Dismiss sign in',
                onPressed: _dismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}