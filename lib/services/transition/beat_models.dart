// lib/services/transition/beat_models.dart
//
// The app's one handle on the Beat This! model: the store that fetches it and the source that runs
// it, built together and driven by two calls. The provider owns one; everything else is tests.
//
//   check()       "look at the rules": the listener changed a setting, or the engine is ticking.
//   source        what the analysis service asks for logits; null where there is no network
//                 (everything but Android), so those platforms keep the Dart tracker.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../thermal_service.dart';
import 'beat_logits_source.dart';
import 'beat_model_store.dart';

class BeatModels {
  BeatModels._(this.store, this.source, this._supported);

  /// [wanted]: AutoMix is the chosen style. [networkOk]: online, not in low-data mode, on Wi-Fi unless
  /// the listener allowed mobile data for analysis. [thermalSevere] reads the phone's state (default:
  /// ThermalService). [directory] is where the files go (default: the app's support folder).
  factory BeatModels.create({
    required bool Function() wanted,
    required Future<bool> Function() networkOk,
    Future<bool> Function()? thermalSevere,
    Future<Directory> Function()? directory,
    bool? supported,
  }) {
    final on = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
    final store = BeatModelStore(
      directory: directory ??
          () async => Directory(p.join((await getApplicationSupportDirectory()).path, 'beat_this')),
      minInterval: const Duration(seconds: 15),
      rules: BeatModelRules(
        wanted: wanted,
        networkOk: networkOk,
        thermalSevere: thermalSevere ??
            () async {
              await ThermalService.instance.refresh();
              return ThermalService.instance.status.value.isSevere;
            },
      ),
    );
    return BeatModels._(store, on ? NativeBeatLogitsSource(store, supported: true) : null, on);
  }

  final BeatModelStore store;

  /// Null where the network cannot run (not Android): the analysis then never asks.
  final BeatLogitsSource? source;

  final bool _supported;
  bool _started = false;

  /// Whether this platform can have the model at all.
  bool get supported => _supported;

  /// Looks at what is on disk (once), then at whether the model is wanted and allowed right now
  /// ([force]: a setting changed, do not wait for the interval). Cheap; never throws.
  void check({bool force = false}) {
    if (!_supported) return;
    unawaited(() async {
      try {
        if (!_started) {
          _started = true;
          await store.init();
        }
        await store.ensure(force: force);
      } catch (e) {
        if (kDebugMode) debugPrint('BeatModels: $e');
      }
    }());
  }

  void dispose() => store.dispose();
}
