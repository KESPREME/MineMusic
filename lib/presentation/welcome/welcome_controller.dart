// lib/presentation/welcome/welcome_controller.dart
//
// Whether the welcome is on screen, and what back does while it is.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../design/tokens/motion.dart';
import '../../services/app_platform.dart';
import '../../services/welcome/welcome_store.dart';
import 'welcome_stage.dart' show WelcomePage;

/// Returns true when it went back a page.
typedef WelcomeBackHandler = bool Function();

/// Make it BEFORE runApp: the first observer to register is asked first, and
/// back must reach the welcome ahead of the app's navigator under it.
class WelcomeController extends ChangeNotifier with WidgetsBindingObserver {
  WelcomeController({
    required WelcomeStore store,
    bool due = false,
    int page = 0,
  })  : _store = store,
        _firstRun = due,
        _page = page,
        _startPage = page {
    WidgetsBinding.instance.addObserver(this);
    // Taken up again where it was left.
    if (due) _waitAtRest();
  }

  void _waitAtRest() {
    if (_page == WelcomePage.ready) {
      _atRest = Timer(Motion.welcomeAtRest, _prepare);
    }
  }

  /// Never throws. A launch by deep link ([openedByLink]) leaves a due welcome
  /// for the next plain one.
  static Future<WelcomeController> forLaunch(
    WelcomeStore store,
    WelcomeLaunch? launch, {
    Future<bool> Function()? openedByLink,
  }) async {
    var due = false;
    var page = 0;
    try {
      final decision = await store.classify(launch);
      page = decision.page;
      due = decision.show && !(await openedByLink?.call() ?? false);
    } catch (e) {
      debugPrint('WelcomeController: $e');
    }
    return WelcomeController(store: store, due: due, page: page);
  }

  final WelcomeStore _store;
  bool _firstRun;
  bool _replay = false;
  bool _revealed = false;
  bool _prepared = false;
  Timer? _atRest;
  int _page;
  int _startPage;
  int _run = 0;
  Future<void>? _finishing;

  /// Set by the screen, through WelcomeBack.
  WelcomeBackHandler? backHandler;

  /// The welcome of a fresh install, not yet finished.
  bool get firstRun => _firstRun;

  /// Seen again from Settings.
  bool get replaying => _replay;

  bool get showing => _firstRun || _replay;

  /// The app is built under the welcome, unseen: its first frames are its
  /// slowest, and the last page is the place to spend them.
  bool get prepared => _prepared || _revealed;

  /// The app shows under the welcome.
  bool get revealed => _revealed;

  /// Where this showing starts.
  int get initialPage => _startPage;

  /// A new number each showing, so the screen starts afresh.
  int get run => _run;

  void replay() {
    if (showing) return;
    _replay = true;
    _revealed = false;
    _page = _startPage = 0;
    _run++;
    notifyListeners();
  }

  void endReplay() {
    if (!_replay) return;
    _replay = false;
    _revealed = false;
    backHandler = null;
    notifyListeners();
  }

  void onPage(int page) {
    if (!showing || _finishing != null || page == _page) return;
    _page = page;
    _atRest?.cancel();
    if (_firstRun) {
      _waitAtRest();
      unawaited(_store.save(WelcomeState(WelcomeStatus.inProgress, page)));
    }
  }

  void _prepare() {
    if (!_firstRun || prepared) return;
    _prepared = true;
    notifyListeners();
  }

  void reveal() {
    if (!showing || _revealed) return;
    _atRest?.cancel();
    _revealed = true;
    notifyListeners();
  }

  /// Stored first, then the welcome goes. A replay stores nothing.
  Future<void> done({required bool skipped}) {
    if (_replay) {
      endReplay();
      return Future.value();
    }
    if (!_firstRun) return Future.value();
    return _finishing ??= () async {
      await _store.save(WelcomeState(
        skipped ? WelcomeStatus.skipped : WelcomeStatus.completed,
        _page,
      ));
      _atRest?.cancel();
      _firstRun = false;
      _revealed = _prepared = false;
      backHandler = null;
      notifyListeners();
    }();
  }

  /// One page back; from the first, out of the replay or out of the app.
  void back() {
    if (!showing || (backHandler?.call() ?? false)) return;
    if (_replay) {
      endReplay();
    } else {
      unawaited(AppPlatform.leaveApp());
    }
  }

  /// A new activity starts without the claim on back (see WelcomeGate).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && showing) {
      SystemNavigator.setFrameworkHandlesBack(true);
    }
  }

  @override
  Future<bool> didPopRoute() async {
    if (!showing) return false;
    back();
    return true;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) =>
      showing && !backEvent.isButtonEvent;

  @override
  void handleCommitBackGesture() => back();

  @override
  void dispose() {
    _atRest?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
