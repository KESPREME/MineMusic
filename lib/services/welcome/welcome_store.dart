// lib/services/welcome/welcome_store.dart
//
// WHO SEES THE WELCOME. Only a truly fresh install, decided from preferences as
// they were before this launch wrote anything. Any doubt means not shown.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_platform.dart';

enum WelcomeStatus { inProgress, completed, skipped, legacy }

@immutable
class WelcomeState {
  const WelcomeState(this.status, [this.page = 0]);

  final WelcomeStatus status;

  /// The page shown last, so a closed process comes back to it.
  final int page;

  String encode() => jsonEncode({'status': status.name, 'page': page});

  /// Null when [raw] is not a state this build can read.
  static WelcomeState? decode(Object? raw) {
    if (raw is! String) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return null;
      final status = WelcomeStatus.values.asNameMap()[m['status']];
      if (status == null) return null;
      final page = m['page'];
      return WelcomeState(status, page is int && page > 0 ? page : 0);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WelcomeState && other.status == status && other.page == page;

  @override
  int get hashCode => Object.hash(status, page);

  @override
  String toString() => 'WelcomeState(${status.name}, $page)';
}

/// What preferences held when the app started.
@immutable
class WelcomeLaunch {
  const WelcomeLaunch({this.stored, this.hasKeys = false});

  /// The value under [WelcomeStore.key], whatever it is.
  final Object? stored;

  /// Whether anything at all was stored.
  final bool hasKeys;
}

@immutable
class WelcomeDecision {
  const WelcomeDecision({this.show = false, this.page = 0, this.write});

  final bool show;
  final int page;

  /// What to store now, if anything.
  final WelcomeState? write;
}

/// [launch] is null when preferences could not be read. The two times are
/// Android's for this install, null or 0 when the host cannot say.
WelcomeDecision decideWelcome(
  WelcomeLaunch? launch, {
  int? installedMs,
  int? updatedMs,
}) {
  if (launch == null) return const WelcomeDecision();
  if (launch.stored != null) {
    // Unreadable is left as it is: never written over unread.
    final state = WelcomeState.decode(launch.stored);
    return state?.status == WelcomeStatus.inProgress
        ? WelcomeDecision(show: true, page: state!.page)
        : const WelcomeDecision();
  }
  const legacy = WelcomeState(WelcomeStatus.legacy);
  if (launch.hasKeys) return const WelcomeDecision(write: legacy);
  if (installedMs == null ||
      updatedMs == null ||
      installedMs <= 0 ||
      updatedMs <= 0) {
    return const WelcomeDecision();
  }
  if (installedMs != updatedMs) return const WelcomeDecision(write: legacy);
  return const WelcomeDecision(
    show: true,
    write: WelcomeState(WelcomeStatus.inProgress),
  );
}

class WelcomeStore {
  WelcomeStore({
    Future<SharedPreferences> Function()? prefs,
    Future<AppInfo> Function()? appInfo,
  })  : _prefs = prefs ?? SharedPreferences.getInstance,
        _appInfo = appInfo ?? AppPlatform.info;

  static const String key = 'welcome_v1';

  final Future<SharedPreferences> Function() _prefs;
  final Future<AppInfo> Function() _appInfo;

  /// Call first thing at launch. Null when preferences cannot be read.
  Future<WelcomeLaunch?> readLaunch() async {
    try {
      final p = await _prefs();
      return WelcomeLaunch(stored: p.get(key), hasKeys: p.getKeys().isNotEmpty);
    } catch (e) {
      debugPrint('WelcomeStore: preferences unreadable: $e');
      return null;
    }
  }

  /// Never throws. The host is asked only when preferences are empty.
  Future<WelcomeDecision> classify(WelcomeLaunch? launch) async {
    AppInfo? info;
    if (launch != null && launch.stored == null && !launch.hasKeys) {
      try {
        info = await _appInfo();
      } catch (_) {}
    }
    final decision = decideWelcome(
      launch,
      installedMs: info?.firstInstallMs,
      updatedMs: info?.lastUpdateMs,
    );
    final write = decision.write;
    if (write != null) await save(write);
    return decision;
  }

  Future<void> save(WelcomeState state) async {
    // A welcome that is over must not come back for one failed write.
    for (var i = 0; i < 3; i++) {
      try {
        if (await (await _prefs()).setString(key, state.encode())) return;
      } catch (e) {
        debugPrint('WelcomeStore: could not save: $e');
      }
    }
  }
}
