import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Empties the cookie jar of the app's web views.
///
/// All of it: a sign-in that starts with anything left over from the one before
/// is a different sign-in on every phone, and picking out Google's cookies by
/// name left some behind. Nothing is lost by it. The saved accounts keep their
/// own copy in the secure store and never read this jar, and nothing is told to
/// Google, so they go on working.
class GoogleCookieCleaner {
  const GoogleCookieCleaner(this._manager);

  final CookieManager _manager;

  /// Never throws, and never waits long: a jar that cannot be emptied must not
  /// keep anyone from signing in.
  Future<void> clear() async {
    try {
      await _manager.deleteAllCookies().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('GoogleCookieCleaner: cookies not cleared: $e');
    }
  }
}
