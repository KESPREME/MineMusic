import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/network_service.dart';

/// `downloadFile` used to loop on success (only failures counted toward
/// `maxRetries`), fetching the same file forever: on a phone, two artwork URLs
/// at ~8 requests a second each, TLS on the UI isolate, for as long as the app
/// ran. One call must mean one request.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a successful download is fetched once and returns', (tester) async {
    // The test binding answers every real HTTP request with 400; this test needs a socket.
    HttpOverrides.global = null;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => <String>['wifi']);
    messenger.setMockStreamHandler(const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
        MockStreamHandler.inline(onListen: (_, __) {}));
    await tester.runAsync(() async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        hits++;
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType('image', 'jpeg')
          ..add(List<int>.generate(4096, (i) => i & 0xff));
        await req.response.close();
      });
      final dir = await Directory.systemTemp.createTemp('dl_once');
      final path = '${dir.path}/art.jpg';
      try {
        final result = await NetworkService()
            .downloadFile('http://127.0.0.1:${server.port}/a.jpg', path)
            .timeout(const Duration(seconds: 10));
        // Give a looping implementation the chance to show itself.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(result, path);
        expect(hits, 1);
        expect(await File(path).length(), 4096);
      } finally {
        await server.close(force: true);
        await dir.delete(recursive: true);
      }
    });
  });
}
