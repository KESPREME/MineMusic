import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/local_music_access.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:shared_preferences/shared_preferences.dart';

/// A phone: what the plugin says, what each dialog answers.
class _Phone {
  _Phone({this.sdk = 34});

  int sdk;
  bool allowed = false;
  ph.PermissionStatus answer = ph.PermissionStatus.granted;

  /// Whether answering the first dialog is enough for the plugin.
  bool answerIsEnough = true;

  final asked = <List<ph.Permission>>[];
  var pluginRequests = 0;
  var settingsOpened = 0;

  late final LocalMusicAccess access = LocalMusicAccess(
    android: true,
    ios: false,
    sdk: () async => sdk,
    status: () async => allowed,
    ask: (wanted) async {
      asked.add(wanted);
      if (answer.isGranted && answerIsEnough) allowed = true;
      return {for (final p in wanted) p: answer};
    },
    pluginRequest: () async {
      pluginRequests++;
      return allowed = true;
    },
    settings: () async => settingsOpened++,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('access', () {
    test('looking never asks', () async {
      final phone = _Phone();
      expect(await phone.access.granted(), isFalse);
      expect(phone.asked, isEmpty);
    });

    test('already granted: no dialog', () async {
      final phone = _Phone()..allowed = true;
      expect(await phone.access.request(), LocalAccess.granted);
      expect(phone.asked, isEmpty);
    });

    test('Android 13+: audio and photos, which the query plugin wants',
        () async {
      final phone = _Phone();
      expect(await phone.access.request(), LocalAccess.granted);
      expect(phone.asked.single,
          [ph.Permission.audio, ph.Permission.photos]);
      expect(phone.pluginRequests, 0);
    });

    test('older Android: storage, then write the plugin way', () async {
      final phone = _Phone(sdk: 30)..answerIsEnough = false;
      expect(await phone.access.request(), LocalAccess.granted);
      expect(phone.asked.single, [ph.Permission.storage]);
      expect(phone.pluginRequests, 1);
    });

    test('refused once, and refused for good', () async {
      final phone = _Phone()..answer = ph.PermissionStatus.denied;
      expect(await phone.access.request(), LocalAccess.denied);
      phone.answer = ph.PermissionStatus.permanentlyDenied;
      expect(await phone.access.request(), LocalAccess.blocked);
      expect(phone.pluginRequests, 0);
    });

    test('a second tap during the dialog is just a no', () async {
      final access = LocalMusicAccess(
        android: true,
        ios: false,
        sdk: () async => 34,
        status: () async => false,
        ask: (_) async => throw PlatformException(code: 'busy'),
      );
      expect(await access.request(), LocalAccess.denied);
    });
  });

  group('provider', () {
    const query = MethodChannel('com.lucasjosino.on_audio_query');
    late MusicProvider p;
    late _Phone phone;
    var scans = 0;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      phone = _Phone();
      LocalMusicAccess.instance = phone.access;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(query, (call) async {
        if (call.method == 'querySongs') scans++;
        return <Object?>[];
      });
      final ready = Completer<void>();
      final original = debugPrint;
      debugPrint = (msg, {wrapWidth}) {
        if (msg != null &&
            msg.contains('Initialization complete') &&
            !ready.isCompleted) {
          ready.complete();
        }
      };
      p = MusicProvider();
      await ready.future
          .timeout(const Duration(seconds: 20), onTimeout: () {});
      debugPrint = original;
      await pumpEventQueue();
    });

    tearDownAll(() {
      LocalMusicAccess.instance = LocalMusicAccess();
      p.dispose();
    });

    setUp(() {
      scans = 0;
      phone
        ..allowed = false
        ..answer = ph.PermissionStatus.granted
        ..asked.clear()
        ..settingsOpened = 0;
    });

    Future<void> resume() async {
      p.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
    }

    test('startup and a plain load show no dialog and read nothing', () async {
      await p.loadLocalMusicFiles();
      expect(phone.asked, isEmpty);
      expect(scans, 0);
      expect(p.localPermissionDenied, isTrue);
      expect(p.localLoadedOnce, isTrue);
      expect(p.errorMessage ?? '', isNot(contains('local files')));
    });

    test('Allow access asks, then scans', () async {
      await p.requestLocalMusicAccess();
      expect(phone.asked, hasLength(1));
      expect(scans, 1);
      expect(p.localPermissionDenied, isFalse);
    });

    test('refused for good opens the settings', () async {
      phone.answer = ph.PermissionStatus.permanentlyDenied;
      await p.requestLocalMusicAccess();
      expect(phone.settingsOpened, 1);
      expect(scans, 0);
    });

    test('allowed in Settings is seen on the way back', () async {
      await p.loadLocalMusicFiles();
      await resume();
      expect(scans, 0, reason: 'still refused');
      phone.allowed = true;
      await resume();
      expect(scans, 1);
      expect(phone.asked, isEmpty);
      expect(p.localPermissionDenied, isFalse);
      await resume();
      expect(scans, 1, reason: 'nothing left to look for');
    });
  });
}
