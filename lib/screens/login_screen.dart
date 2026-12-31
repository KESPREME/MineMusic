import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/navigation/root_navigator.dart';
import '../design/tokens/motion.dart';
import '../design/tokens/space.dart';
import '../presentation/auth/sign_in_browser.dart';
import '../providers/music_provider.dart';
import '../services/account_identity_service.dart';
import '../services/auth_models.dart';
import '../services/auth_service.dart';
import '../services/login_session_probe.dart';
import '../services/sign_in_flow.dart';
import '../widgets/glass_circle_button.dart';

/// Google sign-in, captured into [AuthService].
///
/// The rules are [SignInFlow]'s and the web view is [SignInBrowser]'s; this
/// page brings the two together. Three decisions here each cost a real bug:
///
///  * **It starts from nothing.** The web view is emptied, and that waited for,
///    before Google's first page. A cookie left by an ended session used to
///    pass for a finished sign-in.
///  * **Nothing is captured automatically.** Persisting on page-finish is a
///    race, as the jar settles after the page does. The jar is only read to
///    decide whether to offer the button; nothing is written until it is tapped.
///  * **The session is validated before it is stored.** A jar that can sign a
///    cookie header is not proof of a working session; a jar the API will
///    describe is. See [AccountIdentityService].
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.addAnotherAccount = false,
    this.frame,
    @visibleForTesting this.browser,
    @visibleForTesting this.validate,
  });

  /// Draws the page round the web view in another theme's look; null for the
  /// one here. Only the look: the sign-in is this screen's for every theme.
  final Widget Function(BuildContext context, LoginView view)? frame;

  /// Ask Google for its account chooser. The saved accounts stay as they are.
  final bool addAnotherAccount;

  /// A test's own web view, and its own answer from YouTube.
  final SignInBrowser? browser;
  final ValidateSignIn? validate;

  /// Opens the WebView and returns the saved account id, or null if the user
  /// backed out without completing a sign-in.
  ///
  /// Pushed ABOVE the shell: a sign-in page is full-bleed, and pushing it into
  /// the nested detail navigator would leave the tab bar and the mini-player
  /// floating over Google's sign-in form.
  static Future<String?> open(BuildContext context,
      {bool addAnotherAccount = false}) {
    return pushAboveShell<String>(
      context,
      LoginScreen(addAnotherAccount: addAnotherAccount),
    );
  }

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

typedef ValidateSignIn = Future<AccountSignInOutcome> Function({
  required List<AuthCookie> cookies,
  YouTubeProfile? pageProfile,
});

/// What a page round the sign-in has to show.
typedef LoginView = ({
  Widget webView,

  /// The web view has nothing worth seeing: draw over it.
  bool covered,

  /// 0 to 1 while a page is on its way, else null.
  double? progress,

  /// Whose page it is, for a listener about to type a password; empty while
  /// there is none to see.
  String host,

  /// There is something to say or to press.
  bool panel,
  bool checking,
  bool failed,
  String hint,
  String actionLabel,

  /// Null while there is nothing to do.
  VoidCallback? onAction,
});

class _LoginScreenState extends State<LoginScreen>
    implements SignInBrowserEvents {
  late final SignInBrowser _browser = widget.browser ?? InAppSignInBrowser();
  final SignInFlow _flow = SignInFlow();

  /// The web view, once it may load; a new one for every new start.
  Widget? _view;
  int _starts = 0;
  bool _asChrome = false;

  double? _progress;

  /// Looks at the page now and then: YouTube Music changes without loading,
  /// and its cookies may come a moment after it.
  Timer? _poll;
  static const Duration _pollEvery = Duration(milliseconds: 1500);
  int _looks = 0;
  bool _reading = false;

  /// Counts the pages: what was read of one says nothing about the next.
  int _pages = 0;

  /// A page that shows nothing at all for this long is given up on.
  Timer? _patience;
  static const Duration _longest = Duration(seconds: 30);

  /// The pill floats over every pushed page, and here it lay on the panel with
  /// the one button this page is for.
  MusicProvider? _player;
  bool _pillWasHidden = false;

  void _hidePill() {
    if (!mounted) return;
    final player = _player = context.read<MusicProvider?>();
    if (player == null) return;
    _pillWasHidden = player.hideMiniPlayer;
    player.setHideMiniPlayer(true);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hidePill());
    unawaited(_start());
    _poll = Timer.periodic(_pollEvery, (_) => unawaited(_look()));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _patience?.cancel();
    final player = _player;
    if (player != null && !_pillWasHidden) {
      // After the frame that removes this page: a provider may not notify in it.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => player.setHideMiniPlayer(false));
    }
    super.dispose();
  }

  /// From an empty web view to Google's first page.
  Future<void> _start() async {
    final start = ++_starts;
    _patience?.cancel();
    setState(() {
      _flow.restart();
      _view = null;
      _progress = null;
    });
    await _browser.empty();
    // Never on top of what is left of another session.
    final left = LoginSessionProbe.hasSigningCookie(await _browser.cookies());
    if (!mounted || start != _starts) return;
    if (left) {
      return onUnreachable("The sign-in page couldn't be made ready. Try again, "
          'or restart the app if this goes on.');
    }
    final agent =
        _asChrome ? SignInFlow.asChrome(await _browser.userAgent()) : null;
    if (!mounted || start != _starts) return;
    setState(() => _view = _browser.view(
          SignInFlow.signInUri(chooseAccount: widget.addAnotherAccount),
          this,
          key: ValueKey(start),
          userAgent: agent,
        ));
    _wait();
  }

  void _wait() {
    _patience?.cancel();
    _patience = Timer(
        _longest,
        () => onUnreachable('This is taking too long. Check your connection '
            'and try again.'));
  }

  // --- What the web view tells -----------------------------------------------

  @override
  void onStarted(Uri? url) {
    if (!mounted) return;
    _pages++;
    setState(() => _flow.started(url));
    _wait();
  }

  @override
  void onPainted(Uri? url) {
    if (!mounted) return;
    _patience?.cancel();
    setState(() => _flow.painted(url));
    // YouTube Music knows who is signed in long before its last picture.
    if (SignInFlow.isMusic(url)) unawaited(_look());
  }

  @override
  void onFinished(Uri? url) {
    // Late word of a page that has been left already.
    if (!mounted || _flow.page?.host != url?.host) return;
    _patience?.cancel();
    setState(() => _progress = null);
    unawaited(_look(finished: true, at: url));
  }

  @override
  void onProgress(double progress) {
    if (!mounted) return;
    final next = progress >= 1 ? null : progress;
    if (next != _progress) setState(() => _progress = next);
  }

  @override
  void onUnreachable([String? reason]) {
    if (!mounted) return;
    _patience?.cancel();
    setState(() {
      _progress = null;
      _flow.unreachable(reason);
    });
  }

  /// Reads the page and its cookies, and lets the rules decide.
  Future<void> _look({bool finished = false, Uri? at}) async {
    if (!mounted || _view == null || (_reading && !finished)) return;
    _reading = true;
    final look = ++_looks, page = _pages, start = _starts;
    var step = SignInStep.none;
    try {
      final url = at ?? await _browser.url();
      bool? loggedIn;
      var canSign = false;
      if (SignInFlow.isMusic(url)) {
        final said = (await _browser.config())?['LOGGED_IN'];
        loggedIn = said is bool ? said : null;
        canSign = LoginSessionProbe.hasSigningCookie(await _browser.cookies());
      }
      // It went on, or was looked at again, while it was being read.
      if (!mounted || start != _starts || page != _pages || look != _looks) {
        return;
      }
      setState(() => step = finished
          ? _flow.finished(url, loggedIn: loggedIn, canSign: canSign)
          : _flow.read(url, loggedIn: loggedIn, canSign: canSign));
    } catch (e) {
      debugPrint('LoginScreen: page not read: $e');
    } finally {
      if (look == _looks) _reading = false;
    }
    switch (step) {
      case SignInStep.none:
        break;
      case SignInStep.reload:
        await _browser.reload();
      case SignInStep.asChrome:
        _asChrome = true;
        await _start();
    }
  }

  // --- What the listener does ------------------------------------------------

  void _retry() {
    HapticFeedback.lightImpact();
    unawaited(_start());
  }

  /// Validates the profile on the page, then keeps it.
  Future<void> _useProfile() async {
    if (!_flow.canUse) return;
    HapticFeedback.lightImpact();
    setState(_flow.checking);

    AccountSignInOutcome outcome;
    List<AuthCookie> jar = const [];
    try {
      // As it is now: another account may have been picked since the last look.
      jar = await _browser.cookies();
      final said = await _browser.config();
      outcome = await (widget.validate ??
          AccountIdentityService.validateAndDescribe)(
        cookies: jar,
        pageProfile: LoginSessionProbe.profileFromYtcfg(said),
      );
    } catch (e) {
      debugPrint('LoginScreen: profile not checked: $e');
      outcome = const AccountSignInOutcome.failure(null);
    }
    if (!mounted) return;

    if (!outcome.ok) {
      // Stay and say why. Closing here is what strands people: the account is
      // not saved, and the sheet they came from says signed in.
      setState(() => _flow.notAccepted(outcome.reason));
      HapticFeedback.heavyImpact();
      return;
    }

    final identity = outcome.identity!;
    final profiles = outcome.profiles;
    await AuthService().saveSession(
      cookies: jar,
      email: identity.email.isEmpty ? null : identity.email,
      displayName: identity.name,
      avatarUrl: identity.avatarUrl,
      profile: profiles.isEmpty ? null : profiles.first,
      incomingProfiles: profiles,
    );

    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(AuthService().activeAccountId);
  }

  // --- The page --------------------------------------------------------------

  LoginView get _state => (
        webView: _view ?? const SizedBox.expand(),
        covered: _flow.covered,
        progress: _flow.covered ? null : _progress,
        host: _flow.covered ? '' : _flow.page?.host ?? '',
        panel: _flow.showsPanel,
        checking: _flow.stage == SignInStage.checking,
        failed: _flow.failed && _flow.stage != SignInStage.signedOut,
        hint: _flow.hint,
        actionLabel: _flow.actionLabel,
        onAction: _flow.canUse
            ? _useProfile
            : _flow.canRetry
                ? _retry
                : null,
      );

  @override
  Widget build(BuildContext context) {
    final view = _state;
    if (widget.frame case final frame?) return frame(context, view);

    final theme = Theme.of(context);
    // Opaque, or the shell shows through Google's form.
    final background = theme.scaffoldBackgroundColor;
    final media = MediaQuery.of(context);
    // A band of its own for the close button and the host, clear of the status
    // bar and of the page's own header.
    final pageTop = media.padding.top + 56;
    // The panel rides up on the keyboard and covered the field being typed in.
    final panel = view.panel && media.viewInsets.bottom == 0;

    return Scaffold(
      backgroundColor: background,
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: background)),
          Positioned.fill(top: pageTop, child: view.webView),
          Positioned.fill(
            top: pageTop,
            child: SignInCover(
              shown: view.covered,
              color: background,
              child: view.failed
                  ? Icon(Icons.cloud_off_rounded,
                      size: 56, color: theme.colorScheme.onSurfaceVariant)
                  : const CircularProgressIndicator(),
            ),
          ),
          if (view.progress case final progress?)
            Positioned(
              top: pageTop - 2,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                backgroundColor: Colors.transparent,
              ),
            ),
          Positioned(
            top: media.padding.top + Spacing.xs,
            left: Spacing.md,
            child: GlassCircleButton(
              // Over a web page (a platform view), which only a live surface
              // can frost.
              placement: GlassPlacement.floating,
              onTap: () => Navigator.of(context).maybePop(),
              icon: Icons.close_rounded,
              semanticLabel: 'Close',
            ),
          ),
          if (view.host.isNotEmpty)
            Positioned(
              top: media.padding.top,
              left: 80,
              right: 80,
              height: 56,
              child: SignInHost(view.host,
                  style: theme.textTheme.bodyMedium!.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SignInPanel(
              shown: panel,
              child: _Panel(view: view, bottomInset: media.padding.bottom),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lies over the web view while it has nothing worth seeing, and fades off it.
class SignInCover extends StatelessWidget {
  const SignInCover({
    super.key,
    required this.shown,
    required this.color,
    required this.child,
  });

  final bool shown;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !shown,
        child: ExcludeSemantics(
          excluding: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: Motion.resolve(context, Motion.normal),
            curve: Motion.standard,
            child: ColoredBox(
              color: color,
              // Off the tree when faded: a loader draws every frame.
              child: Align(
                alignment: const Alignment(0, -.25),
                child: shown ? child : null,
              ),
            ),
          ),
        ),
      );
}

/// Whose page this is, as a browser would say.
class SignInHost extends StatelessWidget {
  const SignInHost(this.host, {super.key, required this.style});

  final String host;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock_rounded, size: 14, color: style.color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(host,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
        ],
      );
}

/// Slides the panel in from the edge and out again.
class SignInPanel extends StatelessWidget {
  const SignInPanel({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !shown,
        child: ExcludeSemantics(
          excluding: !shown,
          child: AnimatedSlide(
            offset: Offset(0, shown ? 0 : 1),
            duration: Motion.resolve(context, Motion.emphasized),
            curve: Motion.standard,
            child: child,
          ),
        ),
      );
}

/// Title, honest hint, and the one action there is.
class _Panel extends StatelessWidget {
  const _Panel({required this.view, required this.bottomInset});

  final LoginView view;

  /// The system bar's height: the panel's ground reaches under it, its content
  /// does not. (The page's footer showed in the gap.)
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      // Opaque: a hint over a scrolling page cannot be read.
      color: theme.scaffoldBackgroundColor,
      padding: EdgeInsets.fromLTRB(Spacing.screenX, Spacing.lg, Spacing.screenX,
          Spacing.lg + bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Sign in to YouTube Music',
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: Spacing.xs),
          Semantics(
            liveRegion: true,
            child: Text(
              view.hint,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                  color: view.failed
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: Spacing.md),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: view.onAction,
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48)),
              child: Text(view.actionLabel),
            ),
          ),
        ],
      ),
    );
  }
}
