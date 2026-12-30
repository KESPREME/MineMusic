// Google sign-in for Material You. The web view and the capture are those of
// screens/login_screen.dart (copied: they are private there); only the frame
// round them differs. Nothing is saved until "Use this profile" is tapped, and
// only after the session has been validated.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../providers/music_provider.dart';
import '../../../services/account_identity_service.dart';
import '../../../services/auth_models.dart';
import '../../../services/auth_service.dart';
import '../../../services/google_cookie_cleaner.dart';
import '../../../services/login_session_probe.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_type.dart';

/// Above the shell, full bleed. The saved account id, or null if given up.
Future<String?> openM3SignIn(BuildContext context,
        {bool addAnotherAccount = false}) =>
    pushAboveShell<String>(
        context, M3SignInPage(addAnotherAccount: addAnotherAccount));

class M3SignInPage extends StatefulWidget {
  const M3SignInPage({super.key, this.addAnotherAccount = false});

  final bool addAnotherAccount;

  @override
  State<M3SignInPage> createState() => _M3SignInPageState();
}

enum _LoginPhase {
  /// Page has not exposed a signed-in identity yet. Nothing to offer.
  waiting,

  /// A jar that can sign is present. Awaiting the user's confirmation.
  ready,

  /// Round-tripping the account endpoint.
  checking,

  /// The attempt did not take. [M3SignInPage] holds the reason.
  failed,
}

class _M3SignInPageState extends State<M3SignInPage> {
  final CookieManager _cookieManager = CookieManager.instance();

  /// Whether the WebView has finished painting. Drives the close button, which
  /// is hidden until there is something to close.
  bool _pageReady = false;
  bool _isLoading = true;

  _LoginPhase _phase = _LoginPhase.waiting;
  String? _reason;

  /// Re-arms the read on every navigation and on a slow poll.
  ///
  /// Reading is cheap and side-effect free - it only decides whether to OFFER
  /// the confirm button - so being eager here costs nothing and means the
  /// button is already there when the user looks for it.
  Timer? _pollTimer;

  /// Guards against overlapping reads committing twice.
  bool _busy = false;

  /// A confirmed jar, held between the tap and the validation round trip.
  List<AuthCookie>? _candidate;

  InAppWebViewController? _controller;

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

    if (widget.addAnotherAccount) {
      // Scoped to the Google identity cookies: enough for Google to offer the
      // chooser, without touching the cookies holding any other saved account.
      unawaited(GoogleCookieCleaner(_cookieManager).clear());
    }

    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) unawaited(_refreshReadiness());
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    final player = _player;
    if (player != null && !_pillWasHidden) {
      // After the frame that removes this page: a provider may not notify in it.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => player.setHideMiniPlayer(false));
    }
    super.dispose();
  }

  /// Read the jar and decide whether to offer the confirm button.
  ///
  /// Never writes anything.
  Future<void> _refreshReadiness() async {
    if (_busy || _phase == _LoginPhase.checking) return;
    try {
      final jar = await _readJar();
      if (!mounted) return;
      if (jar.isEmpty || !LoginSessionProbe.hasSigningCookie(jar)) {
        if (_phase != _LoginPhase.failed) {
          setState(() {
            _phase = _LoginPhase.waiting;
            _reason = null;
          });
        }
        return;
      }
      _candidate = jar;
      if (_phase != _LoginPhase.failed) {
        setState(() => _phase = _LoginPhase.ready);
      }
    } catch (e) {
      debugPrint('M3SignInPage: readiness read failed: $e');
    }
  }

  /// Confirm the captured profile, validate it, then commit.
  Future<void> _confirmProfile() async {
    final jar = _candidate;
    if (jar == null || _busy) return;

    _busy = true;
    setState(() {
      _phase = _LoginPhase.checking;
      _reason = null;
    });
    M3Haptics.tap();

    final outcome = await AccountIdentityService.validateAndDescribe(
      cookies: jar,
      pageProfile: await _readProfile(),
    );

    if (!mounted) return;
    _busy = false;

    if (!outcome.ok) {
      // Stay on the screen and say why. Closing here is what strands people:
      // the account is not saved, and the sheet they came from says signed in.
      setState(() {
        _phase = _LoginPhase.failed;
        _reason = outcome.reason ?? 'That sign-in could not be verified.';
      });
      M3Haptics.commit();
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
    M3Haptics.commit();
    Navigator.of(context).pop(AuthService().activeAccountId);
  }

  /// Merge the per-host jars, music origin first so its values win.
  ///
  /// Two platform quirks are handled here and neither is cosmetic:
  ///
  ///  * Android reports `domain` and `expiresDate` only when the WebView
  ///    supports `GET_COOKIE_INFO`, and many builds do not. A null domain
  ///    therefore falls back to the host the cookie was read from, otherwise
  ///    every Android cookie looks host-agnostic.
  ///  * `expiresDate` is milliseconds, while the probe takes seconds. Reading it
  ///    as seconds would date every cookie 50,000 years in the past and silently
  ///    drop the whole jar.
  Future<List<AuthCookie>> _readJar() async {
    final merged = <AuthCookie>[];
    for (final host in LoginSessionProbe.sessionHosts) {
      try {
        final cookies = await _cookieManager.getCookies(url: WebUri(host));
        for (final c in cookies) {
          final name = c.name;
          final value = c.value?.toString() ?? '';
          if (name.isEmpty || value.isEmpty) continue;
          final domain =
              (c.domain?.isNotEmpty ?? false) ? c.domain! : _hostOf(host);
          merged.add(LoginSessionProbe.cookie(
            name: name,
            value: value,
            domain: domain,
            expiresAt: _expiresSeconds(c),
          ));
        }
      } catch (e) {
        debugPrint('M3SignInPage: cookie read failed for $host: $e');
      }
    }
    return LoginSessionProbe.coalesce(merged);
  }

  static int? _expiresSeconds(Cookie cookie) {
    final ms = cookie.expiresDate;
    if (ms == null || ms <= 0) return null;
    return ms ~/ 1000;
  }

  static String _hostOf(String url) => Uri.tryParse(url)?.host ?? '';

  /// Pull the signed-in channel out of the page's ytcfg.
  ///
  /// Best effort. A jar that validates is a real session even if the page never
  /// exposed a profile, and refusing to save over a missing convenience field
  /// would log the user out for nothing.
  Future<YouTubeProfile?> _readProfile() async {
    final controller = _controller;
    if (controller == null) return null;
    try {
      final raw = await controller.evaluateJavascript(
        source: r'''
          (function () {
            if (typeof ytcfg === 'undefined' || !ytcfg.get) return '';
            var out = {
              LOGGED_IN: ytcfg.get('LOGGED_IN'),
              DELEGATED_SESSION_ID: ytcfg.get('DELEGATED_SESSION_ID'),
              SESSION_INDEX: ytcfg.get('SESSION_INDEX'),
              PAGE_CL: ytcfg.get('PAGE_CL'),
              PAGE_ID: ytcfg.get('PAGE_ID')
            };
            return JSON.stringify(out);
          })();
        ''',
      );
      if (raw is! String || raw.isEmpty) return null;
      return LoginSessionProbe.profileFromYtcfg(_decodeLoose(raw));
    } catch (e) {
      debugPrint('M3SignInPage: ytcfg read failed: $e');
      return null;
    }
  }

  /// `evaluateJavascript` hands back whatever the page returned, which is a
  /// JSON string here. Tolerate it arriving already unquoted rather than
  /// discarding a real identity over one layer of encoding.
  Map<String, dynamic>? _decodeLoose(String text) {
    var body = text;
    if (body.length >= 2 && body.startsWith('"') && body.endsWith('"')) {
      body = body.substring(1, body.length - 1);
    }
    for (final candidate in [body, Uri.decodeComponent(body)]) {
      try {
        final decoded = json.decode(candidate);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        // try the next shape
      }
    }
    return null;
  }

  String get _hint {
    switch (_phase) {
      case _LoginPhase.waiting:
        return widget.addAnotherAccount
            ? 'Finish signing in, then use this profile.'
            : 'Sign in with Google, then use this profile.';
      case _LoginPhase.ready:
      case _LoginPhase.checking:
        return 'Switch using the avatar, then use this profile.';
      case _LoginPhase.failed:
        return _reason ?? 'No signed-in profile is available on this page yet.';
    }
  }

  String get _actionLabel {
    switch (_phase) {
      case _LoginPhase.ready:
        return 'Use this profile';
      case _LoginPhase.checking:
        return 'Checking';
      case _LoginPhase.waiting:
      case _LoginPhase.failed:
        return 'Use this profile';
    }
  }

  bool get _actionEnabled => _phase == _LoginPhase.ready || _phase == _LoginPhase.failed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final media = MediaQuery.of(context);
    // A band of its own for the close button, clear of the status bar.
    final pageTop = media.padding.top + 56;
    final typing = media.viewInsets.bottom > 0;
    final failed = _phase == _LoginPhase.failed;
    final busy = _phase == _LoginPhase.checking;

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: scheme.surface)),
          Positioned.fill(top: pageTop, child: _webView()),
          if (_isLoading)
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
          if (_pageReady && !typing)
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
                        _hint,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!.copyWith(
                            color: failed
                                ? scheme.error
                                : scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      M3Button(
                        label: _actionLabel,
                        size: M3ButtonSize.medium,
                        onPressed: _actionEnabled && !busy
                            ? _confirmProfile
                            : null,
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

  Widget _webView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(_signInUrl())),
      initialSettings: InAppWebViewSettings(
        userAgent: _userAgent,
        javaScriptEnabled: true,
        // The WebView is the sign-in surface only; caching it serves a stale
        // consent interstitial on the next attempt.
        cacheEnabled: false,
        clearCache: true,
      ),
      onWebViewCreated: (controller) => _controller = controller,
      onLoadStart: (controller, url) {
        if (mounted) setState(() => _isLoading = true);
      },
      onLoadStop: (controller, url) async {
        final onMusicOrigin =
            url?.host.toLowerCase().contains('music.youtube.com') ?? false;
        if (!mounted) return;
        setState(() {
          _isLoading = false;
          _pageReady = true;
        });

        // ytcfg and the music-scoped cookies do not exist on
        // accounts.google.com. Visit the music origin once, and let its
        // load-stop do the reading with a complete jar.
        if (onMusicOrigin) {
          await _refreshReadiness();
        } else if (LoginSessionProbe.hasSigningCookie(await _readJar())) {
          await _controller?.loadUrl(
            urlRequest: URLRequest(url: WebUri('https://music.youtube.com')),
          );
        }
      },
    );
  }

  /// `prompt=select_account` is what makes "add another account" possible
  /// without deleting the cookies that hold the existing ones.
  String _signInUrl() {
    const base = 'https://accounts.google.com/ServiceLogin?service=youtube';
    return widget.addAnotherAccount ? '$base&prompt=select_account' : base;
  }

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7 Pro) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/119.0.0.0 Mobile Safari/537.36';
}
