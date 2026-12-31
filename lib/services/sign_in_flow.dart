/// The rules of the Google sign-in page, apart from any web view: where the
/// sign-in stands, what to say about it and what may be pressed.
///
/// Two rules carry the rest:
///
///  * Google's own pages are never left on the app's account. Google goes to
///    YouTube Music by itself when it is done (see [signInUri]).
///  * A session is offered only on YouTube Music's own page, when that page
///    says somebody is signed in and there is a cookie to sign requests with.
library;

enum SignInStage {
  /// The web view is made ready; nothing has loaded yet.
  preparing,

  /// On Google's pages (or any other on the way): the page is the listener's.
  google,

  /// Google is done, and YouTube Music is loading.
  returning,

  /// YouTube Music's page, with nobody signed in to it.
  signedOut,

  /// Signed in: the profile can be used.
  ready,

  /// The profile is being checked with YouTube.
  checking,

  /// YouTube did not accept the profile.
  notAccepted,

  /// Google turns this browser away.
  refused,

  /// The page could not be loaded.
  unreachable,
}

/// What the web view should do next.
enum SignInStep {
  none,

  /// Read the page again: it is signed in by its cookies, and does not say so.
  reload,

  /// Start again, as the other kind of browser.
  asChrome,
}

class SignInFlow {
  SignInStage _stage = SignInStage.preparing;
  String? _reason;
  Uri? _page;

  /// On its way, with nothing of it to read yet.
  bool _loading = false;
  bool _painted = false;
  bool _reloaded = false;
  bool _asChrome = false;
  int _unsure = 0;

  SignInStage get stage => _stage;

  /// The page being shown or on its way.
  Uri? get page => _page;
  bool get loading => _loading;

  /// The page shows somebody signed in; what is captured may be offered.
  bool get canUse =>
      _stage == SignInStage.ready || _stage == SignInStage.notAccepted;

  /// Start over is what is left to do.
  bool get canRetry =>
      _stage == SignInStage.signedOut ||
      _stage == SignInStage.refused ||
      _stage == SignInStage.unreachable;

  bool get failed => _stage == SignInStage.notAccepted || canRetry;

  /// Nothing worth seeing is in the web view: draw over it.
  bool get covered =>
      !_painted ||
      _stage == SignInStage.preparing ||
      _stage == SignInStage.returning ||
      _stage == SignInStage.refused ||
      _stage == SignInStage.unreachable;

  /// Google's form gets the whole page: there is nothing to press for us.
  bool get showsPanel =>
      _stage != SignInStage.google && _stage != SignInStage.preparing;

  String get hint => switch (_stage) {
        SignInStage.preparing || SignInStage.google => '',
        SignInStage.returning => 'Opening YouTube Music',
        SignInStage.signedOut =>
          'No one is signed in on this page yet. Sign in with Google to go on.',
        SignInStage.ready =>
          "You're signed in. For another channel, switch with the avatar first.",
        SignInStage.checking => 'Checking your profile with YouTube Music.',
        SignInStage.notAccepted =>
          _reason ?? 'That sign-in could not be verified. Try again.',
        SignInStage.refused =>
          "Google didn't accept this phone's browser. Update Android System "
              'WebView in the Play Store, then try again.',
        SignInStage.unreachable =>
          _reason ?? "The page didn't load. Check your connection and try again.",
      };

  String get actionLabel => switch (_stage) {
        SignInStage.signedOut => 'Sign in with Google',
        SignInStage.refused || SignInStage.unreachable => 'Try again',
        SignInStage.checking => 'Checking',
        _ => 'Use this profile',
      };

  // --- What happens ----------------------------------------------------------

  /// From the beginning, with an empty web view.
  void restart() {
    _stage = SignInStage.preparing;
    _reason = null;
    _page = null;
    _loading = false;
    _painted = false;
    _reloaded = false;
    _unsure = 0;
  }

  void started(Uri? url) {
    _page = url;
    _loading = true;
    if (_stage == SignInStage.checking) return;
    _unsure = 0;
    _reason = null;
    // Another account picked from the avatar goes by way of Google and back.
    _stage = isMusic(url) ? SignInStage.returning : SignInStage.google;
  }

  /// The page has something on it, though parts of it are still on their way.
  void painted(Uri? url) {
    if (_stage == SignInStage.unreachable) return;
    _page = url;
    _loading = false;
    _painted = true;
  }

  /// [loggedIn] is what the page says of itself, null if it says nothing;
  /// [canSign] is whether there is a cookie to sign requests with.
  SignInStep finished(Uri? url, {bool? loggedIn, bool canSign = false}) {
    // The browser's own error page comes to an end as well.
    if (_stage == SignInStage.unreachable) return SignInStep.none;
    painted(url);
    if (isRefusal(url)) {
      if (!_asChrome) {
        _asChrome = true;
        return SignInStep.asChrome;
      }
      _stage = SignInStage.refused;
      return SignInStep.none;
    }
    return read(url, loggedIn: loggedIn, canSign: canSign);
  }

  /// The page is looked at again: YouTube Music goes from page to page without
  /// loading, and its cookies may come a moment after it.
  SignInStep read(Uri? url, {bool? loggedIn, bool canSign = false}) {
    if (_loading ||
        _stage == SignInStage.checking ||
        _stage == SignInStage.refused ||
        _stage == SignInStage.unreachable) {
      return SignInStep.none;
    }
    _page = url;
    if (!isMusic(url)) {
      _stage = SignInStage.google;
      return SignInStep.none;
    }
    if (canSign && loggedIn == false && !_reloaded) {
      _reloaded = true;
      return SignInStep.reload;
    }
    if (canSign && loggedIn == true) {
      _unsure = 0;
      if (_stage != SignInStage.notAccepted) _stage = SignInStage.ready;
    } else if (loggedIn == false) {
      _stage = SignInStage.signedOut;
    } else if (++_unsure > _patience) {
      // Signed in without a cookie to use, or a page that says nothing at all.
      // The jar was empty at the start, so for the second a cookie will do, and
      // the check with YouTube has the last word.
      _stage = canSign ? SignInStage.ready : SignInStage.signedOut;
    }
    return SignInStep.none;
  }

  /// The page itself could not be had.
  void unreachable([String? reason]) {
    _loading = false;
    if (_stage == SignInStage.checking) return;
    _stage = SignInStage.unreachable;
    _reason = reason;
  }

  void checking() {
    _stage = SignInStage.checking;
    _reason = null;
  }

  void notAccepted(String? reason) {
    _stage = SignInStage.notAccepted;
    _reason = reason;
  }

  /// Looks at a page before its cookie, or the lack of one, is taken for it.
  static const int _patience = 3;

  // --- Pages -----------------------------------------------------------------

  static bool isMusic(Uri? url) =>
      url != null && url.host.toLowerCase() == 'music.youtube.com';

  /// Google's page for a browser it will not sign in with.
  static bool isRefusal(Uri? url) {
    if (url == null || url.host.toLowerCase() != 'accounts.google.com') {
      return false;
    }
    return url.path.contains('/signin/rejected') ||
        url.path.contains('/deniedsigninrejected') ||
        url.query.contains('disallowed_useragent');
  }

  /// Google's sign-in, told to go on to YouTube Music by itself. YouTube's own
  /// `/signin` is on the way because it is what sets YouTube's cookies.
  static Uri signInUri({bool chooseAccount = false}) => Uri.https(
        'accounts.google.com',
        '/ServiceLogin',
        {
          'service': 'youtube',
          'ltmpl': 'music',
          'continue': Uri.https('www.youtube.com', '/signin', {
            'action_handle_signin': 'true',
            'app': 'm',
            'next': 'https://music.youtube.com/',
          }).toString(),
          if (chooseAccount) 'prompt': 'select_account',
        },
      );

  /// This phone's own browser line with what marks it as a web view inside an
  /// app left out; null if it is not one we know.
  static String? asChrome(String? userAgent) {
    if (userAgent == null || !userAgent.contains('Chrome/')) return null;
    return userAgent
        .replaceFirst(RegExp(r';\s*wv\)'), ')')
        .replaceFirst(RegExp(r'\s*Version/[\d.]+(?=\s)'), '');
  }
}
