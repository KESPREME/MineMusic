// Whether a screen reader is on.
//
// `MediaQuery.accessibleNavigation` is no answer on Android: ANY accessibility
// service turns it on (a password manager, a button mapper), and then lyrics
// stop following and bars never hide. Android says whether touch exploration is
// on (`screenReader` and `screenReaderChanged` on `mine_music/app`, see
// AppChannel.java). Elsewhere, and until the host has answered, Flutter's flag
// is taken at its word.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_platform.dart';

class ScreenReader {
  ScreenReader({bool? supported})
      : _supported = supported ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// The app-wide service. The first reader starts it.
  static final ScreenReader instance = () {
    final service = ScreenReader();
    unawaited(service.start());
    return service;
  }();

  final bool _supported;

  /// Null until the host has said.
  final ValueNotifier<bool?> _touch = ValueNotifier<bool?>(null);
  bool _started = false;
  bool _disposed = false;

  /// Told when the answer of [isOn] changes other than with the MediaQuery.
  Listenable get changes => _touch;

  bool isOn(BuildContext context) =>
      _touch.value ?? MediaQuery.accessibleNavigationOf(context);

  /// Asks the host and listens for changes. Idempotent, and it never throws.
  Future<void> start() async {
    if (_started || _disposed || !_supported) return;
    _started = true;
    AppPlatform.listenForScreenReaderChanges(_set);
    final on = await AppPlatform.screenReader();
    if (on != null) _set(on);
  }

  void _set(bool on) {
    if (!_disposed) _touch.value = on;
  }

  /// Stands in for the host; null is a host that has not said.
  @visibleForTesting
  void debugSet(bool? on) => _touch.value = on;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_started) AppPlatform.listenForScreenReaderChanges(null);
    _touch.dispose();
  }
}
