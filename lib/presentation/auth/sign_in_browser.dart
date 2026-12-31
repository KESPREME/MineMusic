// The web view of the sign-in page, behind a face a test can wear.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../services/auth_models.dart';
import '../../services/google_cookie_cleaner.dart';
import '../../services/login_session_probe.dart';

/// What the web view tells the page round it.
abstract interface class SignInBrowserEvents {
  void onStarted(Uri? url);

  /// The first of the page is on the screen.
  void onPainted(Uri? url);
  void onFinished(Uri? url);

  /// 0 to 1, of the page on its way.
  void onProgress(double progress);

  /// The page could not be had. [reason] is a sentence to show, if there is a
  /// better one than the usual.
  void onUnreachable([String? reason]);
}

/// One web view, from an empty cookie jar on.
abstract interface class SignInBrowser {
  /// Everything an earlier sign-in left is thrown away. To be waited for: a
  /// leftover session makes Google and YouTube disagree on who is signed in.
  Future<void> empty();

  /// How this phone's web view presents itself.
  Future<String?> userAgent();

  /// The web view at [url], as [userAgent] or as it is.
  Widget view(Uri url, SignInBrowserEvents events,
      {Key? key, String? userAgent});

  Future<void> reload();

  /// Where the page is now: YouTube Music changes it without loading.
  Future<Uri?> url();

  /// What the page says about who is signed in, null if it says nothing.
  Future<Map<String, dynamic>?> config();

  Future<List<AuthCookie>> cookies();
}

class InAppSignInBrowser implements SignInBrowser {
  final CookieManager _jar = CookieManager.instance();
  InAppWebViewController? _controller;

  @override
  Future<void> empty() async {
    await GoogleCookieCleaner(_jar).clear();
    // Or an old consent page is served again. Not the web view's own
    // `clearCache`: that empties the cookies too, and does so while Google's
    // first page is already setting its own.
    try {
      await InAppWebViewController.clearAllCache()
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('SignInBrowser: cache not cleared: $e');
    }
  }

  @override
  Future<String?> userAgent() async {
    try {
      return await InAppWebViewController.getDefaultUserAgent();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget view(Uri url, SignInBrowserEvents events,
      {Key? key, String? userAgent}) {
    return InAppWebView(
      key: key,
      initialUrlRequest: URLRequest(url: WebUri.uri(url)),
      initialSettings: InAppWebViewSettings(
        // The phone's own unless given. A made-up one contradicts what the web
        // view says of itself elsewhere, which Google does compare.
        userAgent: userAgent ?? '',
        javaScriptEnabled: true,
        // Google and YouTube hand the session over between their domains.
        thirdPartyCookiesEnabled: true,
      ),
      onWebViewCreated: (controller) => _controller = controller,
      onLoadStart: (_, url) => events.onStarted(url),
      onPageCommitVisible: (_, url) => events.onPainted(url),
      onProgressChanged: (_, progress) => events.onProgress(progress / 100),
      onLoadStop: (_, url) => events.onFinished(url),
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame != true) return;
        final type = error.type;
        if (type == WebResourceErrorType.CANCELLED) return;
        if (type == WebResourceErrorType.UNSUPPORTED_SCHEME) {
          // "Open app" and the like: no page, so the one before.
          controller.goBack();
          return;
        }
        events.onUnreachable();
      },
      onReceivedHttpError: (_, request, response) {
        if (request.isForMainFrame == true &&
            (response.statusCode ?? 0) >= 500) {
          events.onUnreachable(
              "The page isn't available right now. Try again in a moment.");
        }
      },
      onRenderProcessGone: (_, __) => events.onUnreachable(
          'The sign-in page was closed by the phone. Try again.'),
    );
  }

  @override
  Future<void> reload() async => _controller?.reload();

  @override
  Future<Uri?> url() async => _controller?.getUrl();

  @override
  Future<Map<String, dynamic>?> config() async {
    final raw = await _controller?.evaluateJavascript(source: r'''
      (function () {
        if (typeof ytcfg === 'undefined' || !ytcfg.get) return '';
        return JSON.stringify({
          LOGGED_IN: ytcfg.get('LOGGED_IN'),
          DELEGATED_SESSION_ID: ytcfg.get('DELEGATED_SESSION_ID'),
          SESSION_INDEX: ytcfg.get('SESSION_INDEX'),
          PAGE_CL: ytcfg.get('PAGE_CL'),
          PAGE_ID: ytcfg.get('PAGE_ID')
        });
      })();
    ''');
    return decodeLoose(raw);
  }

  /// `evaluateJavascript` hands back whatever the page returned, a JSON string
  /// here. Tolerates it unquoted or already read rather than throwing a real
  /// identity away over one layer of encoding.
  @visibleForTesting
  static Map<String, dynamic>? decodeLoose(Object? raw) {
    var value = raw;
    for (var i = 0; i < 2 && value is String; i++) {
      if (value.isEmpty) return null;
      try {
        value = json.decode(value);
      } catch (_) {
        return null;
      }
    }
    return value is Map ? value.cast<String, dynamic>() : null;
  }

  /// The jars of the hosts as one.
  ///
  /// Android gives `domain` and `expiresDate` only when the web view can tell
  /// them; without a domain it is the host it was read from. `expiresDate` is
  /// in milliseconds, the probe takes seconds.
  @override
  Future<List<AuthCookie>> cookies() async {
    final all = <AuthCookie>[];
    for (final host in LoginSessionProbe.sessionHosts) {
      try {
        for (final c in await _jar.getCookies(url: WebUri(host))) {
          final value = c.value?.toString() ?? '';
          if (c.name.isEmpty || value.isEmpty) continue;
          final expires = c.expiresDate;
          all.add(LoginSessionProbe.cookie(
            name: c.name,
            value: value,
            domain: (c.domain?.isNotEmpty ?? false)
                ? c.domain!
                : Uri.parse(host).host,
            expiresAt:
                expires == null || expires <= 0 ? null : expires ~/ 1000,
          ));
        }
      } catch (e) {
        debugPrint('SignInBrowser: cookies of $host not read: $e');
      }
    }
    return LoginSessionProbe.coalesce(all);
  }
}
