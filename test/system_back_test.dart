import 'dart:io' as io;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, ValueKey;
import 'package:flutter_test/flutter_test.dart';

import 'support/flight_scene.dart';

/// From Android 13 on, the app tells the system beforehand whether it takes the
/// next back. When the last word is "no", back leaves the app without the app
/// ever hearing of it.
void main() {
  late io.Directory dir;
  setUpAll(() => dir = setUpFlightScene());
  tearDownAll(() => tearDownFlightScene(dir));

  testWidgets('opening the player does not hand back over to Android',
      (tester) async {
    final said = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
          said.add(call.arguments as bool);
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final scene = await mountFlightScene(tester, aboveTheNavigator: true);
    await tester.tap(find.byKey(const ValueKey('mini_player_lens')));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await scene.park(1);

    expect(said, isNotEmpty);
    expect(said.last, isTrue, reason: 'the shell takes every back: $said');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
