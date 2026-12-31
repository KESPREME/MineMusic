// Run by flutter_test round every test file.

import 'dart:async';

import 'package:flutter/foundation.dart' show BindingBase;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/artist_art/artist_art_service.dart';

/// MusicProvider listens to the phone's connectivity as soon as it is made.
/// With nobody there to answer, the error is reported some time later and fails
/// whichever widget test is running by then.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() {
    // No artist page asks Apple anything unless its test puts a fake here.
    ArtistArtService.instance = ArtistArtService(
      client: MockClient((_) async => http.Response('', 503)),
      directory: () async => null,
    );
    // Never made here: it would cut plain tests off from the network.
    if (BindingBase.debugBindingType() == null) return;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel(
                'dev.fluttercommunity.plus/connectivity_status'),
            (call) async => null);
  });
  await testMain();
}
