import 'package:flutter/material.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../screens/login_screen.dart' show LoginScreen, LoginView;
import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../player/m3_mini_host.dart';
import '../../tokens/m3_type.dart';

/// Above the shell, full bleed. The saved account id, or null if given up.
Future<String?> openM3SignIn(BuildContext context,
        {bool addAnotherAccount = false}) =>
    pushAboveShell<String>(
        context, M3SignInPage(addAnotherAccount: addAnotherAccount));

/// The app's one Google sign-in, in this theme's look.
class M3SignInPage extends StatelessWidget {
  const M3SignInPage({super.key, this.addAnotherAccount = false});

  final bool addAnotherAccount;

  @override
  Widget build(BuildContext context) => LoginScreen(
      addAnotherAccount: addAnotherAccount,
      frame: (context, view) => M3SignInFrame(view));
}

class M3SignInFrame extends StatelessWidget {
  const M3SignInFrame(this.view, {super.key});

  final LoginView view;

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final media = MediaQuery.of(context);
    // A band of its own for the close button, clear of the status bar.
    final pageTop = media.padding.top + 56;
    final typing = media.viewInsets.bottom > 0;

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: scheme.surface)),
          Positioned.fill(top: pageTop, child: view.webView),
          if (view.loading)
            Positioned.fill(
              top: pageTop,
              child: ColoredBox(
                color: scheme.surface,
                child: const Center(child: M3LoadingIndicator()),
              ),
            ),
          PositionedDirectional(
            top: media.padding.top + 4,
            start: 8,
            child: M3IconButton(
              icon: Icons.close_rounded,
              semanticLabel: 'Close',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (view.pageReady && !typing)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: scheme.surfaceContainer,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      16, 16, 16, 16 + media.padding.bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Sign in to YouTube Music',
                          style: type.emphasized.titleLarge!
                              .copyWith(color: scheme.onSurface)),
                      const SizedBox(height: 4),
                      Text(
                        view.hint,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!.copyWith(
                            color: view.failed
                                ? scheme.error
                                : scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      M3Button(
                        label: view.actionLabel,
                        size: M3ButtonSize.medium,
                        onPressed: view.onConfirm,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
