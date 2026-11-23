import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/thermal_service.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

/// A STALE "SEVERE" MUST NOT KEEP AUTOMIX OFF.
///
/// The OS thermal listener lives and dies with the activity, but the Dart
/// engine outlives it (audio_service keeps it so playback survives the UI being
/// swiped away). A status heard before that can therefore go stale for as long
/// as the engine runs. Before it refuses a job for heat, the analysis service
/// asks the host once more. This file uses the real app-wide [ThermalService]
/// (the one production uses) with the host faked.

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The native side telling Dart the OS changed.
Future<void> _hostPushes(int status) => _messenger.handlePlatformMessage(
      AppPlatform.channel.name,
      AppPlatform.channel.codec
          .encodeMethodCall(MethodCall('thermalChanged', status)),
      (_) {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // What the phone reports when asked now.
  var hostNow = 0;
  final decoded = <String>[];
  late AnalysisService service;

  setUp(() {
    hostNow = 0;
    decoded.clear();
    _messenger.setMockMethodCallHandler(AppPlatform.channel, (call) async {
      return call.method == 'thermalStatus' ? hostNow : null;
    });
    service = AnalysisService(
      locate: (id) async => const AnalysisSource.file('/songs/a.m4a'),
      isEnabled: () => true,
      allowCellular: () => false,
      onResult: () {},
      store: MemoryAnalysisStore(),
      supported: true,
      // No `thermal:` override: this is the production wiring.
      decode: (path, rate) async {
        decoded.add(path);
        return DecodedAudio(Int16List(rate * 3));
      },
      run: (input) async => TrackAnalysis(
        trackId: input.trackId,
        durationMs: input.durationMs,
        bpm: 120,
        beatConfidence: 0.9,
      ),
    );
  });

  tearDown(() {
    service.dispose();
    _messenger.setMockMethodCallHandler(AppPlatform.channel, null);
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('a severe status that the phone has since cooled from does not refuse the job',
      () async {
    // The service heard "severe" while the UI was alive...
    ThermalService.instance;
    await settle();
    await _hostPushes(ThermalStatus.severe.index);
    expect(ThermalService.instance.isSevere, isTrue);

    // ...the activity went away, the phone cooled, nobody told Dart.
    hostNow = ThermalStatus.none.index;
    service.request('a', durationMs: 200000);
    await settle();

    expect(decoded, ['/songs/a.m4a'], reason: 'the job must have run');
    expect(ThermalService.instance.isSevere, isFalse,
        reason: 'the refreshed status is kept for everyone else too');
  });

  test('a phone that is still hot is still refused after the refresh',
      () async {
    hostNow = ThermalStatus.severe.index;
    service.request('a', durationMs: 200000);
    await settle();

    expect(decoded, isEmpty);
    expect(ThermalService.instance.isSevere, isTrue);
  });

  test('a host that cannot answer does not stop a cool phone analysing',
      () async {
    _messenger.setMockMethodCallHandler(
      AppPlatform.channel,
      (call) async => throw PlatformException(code: 'APP'),
    );
    await _hostPushes(ThermalStatus.none.index);
    service.request('a', durationMs: 200000);
    await settle();

    expect(decoded, ['/songs/a.m4a']);
  });
}
