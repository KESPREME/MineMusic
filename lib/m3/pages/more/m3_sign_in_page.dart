import 'package:flutter/material.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../screens/login_screen.dart' 
    show LoginScreen, LoginView, SignInHost;
import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../motion/m3_spring_builder.dart';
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
    // A band of its own for the close button and the host, clear of the status
    // bar.
    final pageTop = media.padding.top + 56;
    // The panel would ride up on the keyboard over the field being typed in.
    final panel = view.panel && media.viewInsets.bottom == 0;

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: scheme.surface)),
          Positioned.fill(top: pageTop, child: view.webView),
          Positioned.fill(
            top: pageTop,
            child: IgnorePointer(
              ignoring: !view.covered,
              child: ExcludeSemantics(
                excluding: !view.covered,
                child: M3SpringBuilder(
                  target: view.covered ? 1 : 0,
                  spring: (m) => m.effectsDefault,
                  builder: (context, t, child) =>
                      Opacity(opacity: t.clamp(0.0, 1.0), child: child),
                  child: ColoredBox(
                    color: scheme.surface,
                    child: Align(
                      alignment: const Alignment(0, -.25),
                      child: !view.covered
                          ? null
                          : view.failed
                              ? Icon(Icons.cloud_off_rounded,
                                  size: 56, color: scheme.onSurfaceVariant)
                              : const M3LoadingIndicator(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (view.progress case final progress?)
            Positioned(
              top: pageTop - 4,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(value: progress, minHeight: 4),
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
          if (view.host.isNotEmpty)
            Positioned(
              top: media.padding.top,
              left: 64,
              right: 64,
              height: 56,
              child: SignInHost(view.host,
                  style: type.baseline.bodyMedium!
                      .copyWith(color: scheme.onSurfaceVariant)),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !panel,
              child: ExcludeSemantics(
                excluding: !panel,
                child: M3SpringBuilder(
                  target: panel ? 0 : 1,
                  builder: (context, t, child) => FractionalTranslation(
                      // Not off the edge it stands on.
                      translation: Offset(0, t.clamp(0.0, 1.0)),
                      child: child),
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
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              view.hint,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: type.baseline.bodyMedium!.copyWith(
                                  color: view.failed
                                      ? scheme.error
                                      : scheme.onSurfaceVariant),
                            ),
                          ),
                          const SizedBox(height: 12),
                          M3Button(
                            label: view.actionLabel,
                            size: M3ButtonSize.medium,
                            onPressed: view.onAction,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
