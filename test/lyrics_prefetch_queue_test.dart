// The prefetch queue follows what is coming up now: skipping through songs does
// not leave their lookups lined up in front of the next one's.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';

import 'support/fake_lyrics_world.dart';

Map<String, String> _upcoming(String title) =>
    {'title': title, 'artist': 'Artist', 'videoId': '', 'durationMs': '200000'};

void main() {
  test('songs no longer coming up are not looked up', () async {
    final world = FakeLyricsWorld();
    final asked = <String>{};
    final gate = Completer<void>();
    for (final p in LyricsProvider.values) {
      world[p].answer = (args) async {
        final title = args['title'] as String?;
        if (title != null) asked.add(title);
        if (title == 'One') await gate.future;
        return null;
      };
    }

    world.service.prefetchLyrics([for (final t in ['One', 'Two']) _upcoming(t)]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // The listener skipped on while the first was still being looked up.
    world.service.prefetchLyrics([_upcoming('Nine')]);
    gate.complete();
    await Future<void>.delayed(const Duration(seconds: 1));

    expect(asked, containsAll(<String>['One', 'Nine']));
    expect(asked, isNot(contains('Two')));
  });
}
