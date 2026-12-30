import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lock_screen/lock_screen_lyrics.dart';
import 'package:music_streaming_app/services/lock_screen/lock_screen_platform.dart';
import 'package:music_streaming_app/services/lock_screen/lock_screen_service.dart';
import 'package:music_streaming_app/services/lock_screen/lock_screen_settings.dart';
import 'package:music_streaming_app/widgets/liquid_switch.dart';
import 'package:music_streaming_app/widgets/settings/items/lock_screen_items.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android's side of the channel: whether access is granted, and what was asked.
class FakeAndroid {
  bool granted = false;
  bool pageOpens = true;

  /// When set, the next access check waits for it.
  Completer<bool>? holdCheck;

  final List<MethodCall> calls = [];

  Iterable<MethodCall> of(String method) =>
      calls.where((c) => c.method == method);

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel(LockScreenPlatform.channelName), (call) async {
      calls.add(call);
      switch (call.method) {
        case 'canDrawOverlays':
          final held = holdCheck;
          if (held != null) {
            holdCheck = null;
            return held.future;
          }
          return granted;
        case 'openAccessSettings':
          return pageOpens;
      }
      return null;
    });
  }
}

class FakeMusic extends ChangeNotifier implements MusicProvider {
  Track? track;
  List<LyricsEntry>? lyrics;
  bool playing = false;

  @override
  Track? get currentTrack => track;

  @override
  List<LyricsEntry>? get currentLyrics => lyrics;

  @override
  bool get isPlaying => playing;

  void change() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: '',
      previewUrl: '',
      albumArtUrl: '',
      source: 'youtube',
    );

List<LyricsEntry> _lines() => [
      LyricsEntry(timeMs: 1000, text: ' first '),
      LyricsEntry(timeMs: 4000, text: '♪'),
      LyricsEntry(timeMs: 5000, text: ''),
      LyricsEntry(timeMs: 9000, text: 'second', endMs: 9800),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late FakeAndroid android;
  late LockScreenSettings settings;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    android = FakeAndroid()..install();
    settings = LockScreenSettings();
    LockScreenSettings.instance = settings;
  });
  tearDown(() => settings.dispose());

  group('lyric payload', () {
    Map<String, Object> payload(List<LyricsEntry>? lyrics) => lockScreenLyrics(
        trackId: 'id', title: 'T', artist: 'A', lyrics: lyrics);

    test('carries each line with its times and marks the breaks once', () {
      final p = payload(_lines());
      expect(p['trackId'], 'id');
      expect(p['title'], 'T');
      expect(p['artist'], 'A');
      expect(p['lines'], [
        {'start': 1000, 'end': 4000, 'text': 'first', 'gap': false},
        {'start': 4000, 'end': 5000, 'text': '', 'gap': true},
        {'start': 9000, 'end': 9800, 'text': 'second', 'gap': false},
      ]);
    });

    test('words with no times, or none at all, give no lines', () {
      expect(payload(null)['lines'], isEmpty);
      expect(payload(const [])['lines'], isEmpty);
      expect(
          payload([
            LyricsEntry(timeMs: 0, text: 'a'),
            LyricsEntry(timeMs: 0, text: 'b'),
          ])['lines'],
          isEmpty);
    });
  });

  group('settings and access', () {
    test('both are off to begin with', () async {
      await settings.load();
      expect(settings.enabled, isFalse);
      expect(settings.showWhilePaused, isFalse);
      expect(settings.accessRemoved, isFalse);
    });

    test('with access already granted the switch is simply on, and saved',
        () async {
      android.granted = true;
      expect(await settings.turnOn(), isFalse);
      expect(settings.enabled, isTrue);
      expect(android.of('openAccessSettings'), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LockScreenSettings.enabledKey), isTrue);
    });

    test('without access it stays off until Android grants it', () async {
      expect(await settings.turnOn(), isTrue);
      expect(settings.enabled, isFalse);
      expect(await settings.openAccessPage(), isTrue);
      expect(settings.awaitingAccess, isTrue);

      // Back without granting: still off.
      await settings.resumed();
      expect(settings.enabled, isFalse);

      android.granted = true;
      await settings.resumed();
      expect(settings.enabled, isTrue);
      expect(settings.awaitingAccess, isFalse);
    });

    test('access that arrives without having been asked for turns nothing on',
        () async {
      await settings.load();
      android.granted = true;
      await settings.resumed();
      expect(settings.enabled, isFalse);
    });

    test('a page that will not open is not waited for', () async {
      android.pageOpens = false;
      await settings.turnOn();
      expect(await settings.openAccessPage(), isFalse);
      expect(settings.awaitingAccess, isFalse);
    });

    test('access taken away reads as off, and why; given back, on again',
        () async {
      android.granted = true;
      await settings.turnOn();

      android.granted = false;
      await settings.resumed();
      expect(settings.enabled, isFalse);
      expect(settings.accessRemoved, isTrue);

      android.granted = true;
      await settings.resumed();
      expect(settings.enabled, isTrue);
      expect(settings.accessRemoved, isFalse);
    });

    test('turning it off wins over an access check still in flight', () async {
      await settings.load();
      final held = Completer<bool>();
      android.holdCheck = held;
      final turningOn = settings.turnOn();
      await Future<void>.delayed(Duration.zero);
      await settings.turnOff();
      held.complete(true);
      expect(await turningOn, isFalse);
      expect(settings.enabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LockScreenSettings.enabledKey), isFalse);
    });

    test('what was chosen is there the next time', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        LockScreenSettings.enabledKey: true,
        LockScreenSettings.pausedKey: true,
      });
      android.granted = true;
      await settings.load();
      expect(settings.enabled, isTrue);
      expect(settings.showWhilePaused, isTrue);
    });
  });

  group('the bridge to the player', () {
    late FakeMusic music;
    late LockScreenService service;

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    setUp(() {
      music = FakeMusic()
        ..track = _track('a')
        ..lyrics = _lines();
      service = LockScreenService(music: music, settings: settings);
    });
    tearDown(() => service.dispose());

    Map<dynamic, dynamic> last(String method) =>
        android.of(method).last.arguments as Map<dynamic, dynamic>;

    test('sends no lyrics while the setting is off', () async {
      service.start();
      await settle();
      music.change();
      expect(last('configure')['enabled'], isFalse);
      expect(android.of('setLyrics'), isEmpty);
    });

    test('sends the lyrics once, and again when the song or words change',
        () async {
      android.granted = true;
      service.start();
      await settings.turnOn();
      await settle();
      expect(last('configure')['enabled'], isTrue);
      expect(last('setLyrics')['trackId'], 'a');
      expect((last('setLyrics')['lines'] as List).length, 3);

      final sent = android.of('setLyrics').length;
      music.change();
      music.change();
      await settle();
      expect(android.of('setLyrics').length, sent);

      music.track = _track('b');
      music.lyrics = null;
      music.change();
      await settle();
      expect(last('setLyrics')['trackId'], 'b');
      expect(last('setLyrics')['lines'], isEmpty);

      music.lyrics = _lines();
      music.change();
      await settle();
      expect((last('setLyrics')['lines'] as List).length, 3);
    });

    test('tells the native side again when playing starts', () async {
      android.granted = true;
      service.start();
      await settings.turnOn();
      await settle();
      final sent = android.of('configure').length;

      music.playing = true;
      music.change();
      music.change();
      await settle();
      expect(android.of('configure').length, sent + 1);
    });

    test('turned off and on, the lyrics are sent afresh', () async {
      android.granted = true;
      service.start();
      await settings.turnOn();
      await settle();
      await settings.turnOff();
      await settle();
      expect(last('configure')['enabled'], isFalse);
      final sent = android.of('setLyrics').length;
      await settings.turnOn();
      await settle();
      expect(android.of('setLyrics').length, sent + 1);
    });
  });

  group('the switches', () {
    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [LockScreenPlayerItem(), LockScreenPausedItem()],
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    bool on(WidgetTester tester) =>
        tester.widget<LiquidSwitch>(find.byType(LiquidSwitch).first).value;

    Future<void> resume(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    testWidgets('explains first, then opens Android, and is on once granted',
        (tester) async {
      await pump(tester);
      expect(on(tester), isFalse);

      await tester.tap(find.text('Lock screen player'));
      await tester.pumpAndSettle();
      expect(find.text('One permission first'), findsOneWidget);
      expect(android.of('openAccessSettings'), isEmpty);

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(android.of('openAccessSettings'), hasLength(1));
      expect(on(tester), isFalse);

      android.granted = true;
      await resume(tester);
      expect(on(tester), isTrue);
    });

    testWidgets('"Not now" opens nothing', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Lock screen player'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(android.of('openAccessSettings'), isEmpty);
      android.granted = true;
      await resume(tester);
      expect(on(tester), isFalse);
    });

    testWidgets('says why it went off when access was removed', (tester) async {
      android.granted = true;
      await pump(tester);
      await tester.tap(find.text('Lock screen player'));
      await tester.pumpAndSettle();
      expect(on(tester), isTrue);

      android.granted = false;
      await resume(tester);
      expect(on(tester), isFalse);
      expect(find.text(kLockScreenAccessRemoved), findsOneWidget);
    });
  });
}
