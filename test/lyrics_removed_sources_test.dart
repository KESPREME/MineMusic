// Two lyric sources were removed. Nothing they left behind may come back: not a
// request, not a saved choice, not the key.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';

import 'support/fake_lyrics_world.dart';

const _removed = [
  'musixmatch',
  'paxSenix',
  'paxSenixSpotify',
  'paxSenixMusixmatch',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('no source file can reach either host', () {
    final hosts = RegExp(r'paxsenix\.org|musixmatch\.com', caseSensitive: false);
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            hosts.hasMatch(file.readAsStringSync()))
          file.path,
    ];
    expect(offenders, isEmpty);
    expect(
      LyricsProvider.values.map((p) => p.name).toSet().intersection(
            _removed.toSet(),
          ),
      isEmpty,
    );
  });

  test('a saved order and enabled set keep the listener\'s order for the rest',
      () async {
    SharedPreferences.setMockInitialValues({
      'lyrics_providers_order': [
        'lrclib',
        'musixmatch',
        'paxSenix',
        'kugou',
        'paxSenixSpotify',
        'lrcRed',
      ],
      'lyrics_providers_enabled': ['musixmatch', 'kugou', 'paxSenix'],
    });
    final service = FakeLyricsWorld().service;
    await service.initialize();

    final names = service.providerOrder.map((p) => p.name).toList();
    expect(names.toSet().intersection(_removed.toSet()), isEmpty);
    final kept = names.where(const ['lrclib', 'kugou', 'lrcRed'].contains);
    expect(kept, ['lrclib', 'kugou', 'lrcRed']);
    expect(service.enabledProviders, {LyricsProvider.kugou});
  });

  test('an enabled set of only removed sources does not end up empty',
      () async {
    SharedPreferences.setMockInitialValues({
      'lyrics_providers_order': ['musixmatch', 'paxSenix'],
      'lyrics_providers_enabled': ['musixmatch', 'paxSenixMusixmatch'],
    });
    final service = FakeLyricsWorld().service;
    await service.initialize();

    expect(service.providerOrder,
        LyricsService.defaultProviderOrder.where((p) => p.isOffered));
    expect(service.enabledProviders,
        LyricsService.defaultProviderOrder.toSet());
  });

  test('the old API key is deleted on load, once', () async {
    final first = FakeLyricsWorld();
    await first.service.initialize();
    expect(first.forgottenSecrets, ['paxsenix_api_key']);

    final nextStart = FakeLyricsWorld();
    await nextStart.service.initialize();
    expect(nextStart.forgottenSecrets, isEmpty);
  });

  test('a delete that fails is tried again at the next start', () async {
    var attempts = 0;
    LyricsService failing() => LyricsService.forTesting(
          cache: FakeLyricsCache(),
          forgetSecret: (_) async {
            attempts++;
            throw StateError('keystore is unusable');
          },
        );

    await failing().initialize();
    await failing().initialize();
    expect(attempts, 2);
  });
}
