// lib/services/lock_screen/lock_screen_settings.dart
//
// The lock screen player's two settings, and the access it needs.
//
// The switch is on only when the listener asked for it AND Android has granted
// "Display over other apps". The two are kept apart so that access taken away
// later reads as "off, and why", and access given back restores what was asked.

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lock_screen_platform.dart';

class LockScreenSettings extends ChangeNotifier with WidgetsBindingObserver {
  LockScreenSettings({
    this.platform = const LockScreenPlatform(),
    Future<SharedPreferences> Function()? prefs,
  }) : _prefs = prefs ?? SharedPreferences.getInstance;

  /// The app's one instance; a test puts its own here.
  static LockScreenSettings instance = LockScreenSettings();

  static const String enabledKey = 'lock_screen_player';
  static const String pausedKey = 'lock_screen_show_paused';

  final LockScreenPlatform platform;
  final Future<SharedPreferences> Function() _prefs;

  bool _wanted = false;
  bool _showWhilePaused = false;
  bool _granted = false;
  bool _awaitingAccess = false;
  bool _loaded = false;
  bool _disposed = false;
  Future<void>? _loading;

  /// Moved by every choice the listener makes, so an access check that was
  /// already in flight does not undo a newer one.
  int _intent = 0;

  bool get loaded => _loaded;

  /// What the switch shows and what the native side is told.
  bool get enabled => _wanted && _granted;

  /// It was on, and Android has since taken the access away.
  bool get accessRemoved => _loaded && _wanted && !_granted;

  /// The listener was sent to Android's page and access has not come yet.
  bool get awaitingAccess => _awaitingAccess;

  bool get showWhilePaused => _showWhilePaused;

  Future<void> load() => _loading ??= _load();

  /// Reads the stored choices again (a restore). Nothing to do before [load].
  Future<void> reload() async {
    if (_loading == null) return;
    await _loading;
    final prefs = await _prefs();
    _wanted = prefs.getBool(enabledKey) ?? false;
    _showWhilePaused = prefs.getBool(pausedKey) ?? false;
    _intent++;
    if (!_disposed) notifyListeners();
  }

  Future<void> _load() async {
    try {
      final prefs = await _prefs();
      _wanted = prefs.getBool(enabledKey) ?? false;
      _showWhilePaused = prefs.getBool(pausedKey) ?? false;
    } catch (e) {
      debugPrint('Lock screen settings could not be read: $e');
    }
    _granted = await platform.canDrawOverlays();
    if (_disposed) return;
    _loaded = true;
    WidgetsBinding.instance.addObserver(this);
    notifyListeners();
  }

  /// The switch turned on. True when access is missing: the caller explains it
  /// and then calls [openAccessPage]; the switch stays off until it is granted.
  Future<bool> turnOn() async {
    await load();
    final intent = ++_intent;
    final granted = await platform.canDrawOverlays();
    if (intent != _intent || _disposed) return false;
    _granted = granted;
    if (granted) await _setWanted(true);
    notifyListeners();
    return !granted;
  }

  /// False when Android's page could not be opened.
  Future<bool> openAccessPage() async {
    _awaitingAccess = true;
    final opened = await platform.openAccessSettings();
    if (!opened) _awaitingAccess = false;
    return opened;
  }

  Future<void> turnOff() async {
    await load();
    _intent++;
    _awaitingAccess = false;
    final write = _setWanted(false);
    notifyListeners();
    await write;
  }

  Future<void> setShowWhilePaused(bool value) async {
    await load();
    _showWhilePaused = value;
    notifyListeners();
    await _write(pausedKey, value);
  }

  /// Back in the app: access may have been granted or removed meanwhile.
  Future<void> resumed() async {
    if (!_loaded) return;
    final intent = _intent;
    final granted = await platform.canDrawOverlays();
    if (intent != _intent || _disposed) return;
    final arrived = _awaitingAccess && granted;
    if (granted == _granted && !arrived) return;
    _granted = granted;
    if (arrived) {
      _awaitingAccess = false;
      await _setWanted(true);
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) resumed();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_loaded) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _setWanted(bool value) {
    _wanted = value;
    return _write(enabledKey, value);
  }

  Future<void> _write(String key, bool value) async {
    try {
      await (await _prefs()).setBool(key, value);
    } catch (e) {
      debugPrint('Lock screen setting could not be saved: $e');
    }
  }
}
