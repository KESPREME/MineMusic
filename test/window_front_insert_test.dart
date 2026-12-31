// The song before is put in front of the one that has started, for the previous
// button. The player's list has it at once and its index only follows, and for
// that moment the two name the song before: it came back on screen, and into the
// history, at the start of every song. The real AudioService and just_audio.

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/services/audio_service.dart';

import 'support/fake_just_audio.dart';

IndexedAudioSource _source(String id) =>
    AudioSource.uri(Uri.parse('https://x/$id'),
        tag: MediaItem(id: id, title: id));

Future<void> _wait([int ms = 60]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('what follows is taken out meanwhile: the playing song stays', () async {
    mockAudioChannels();
    final platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    final audio = AudioService();
    addTearDown(audio.dispose);

    audio.playSources([_source('now')]).ignore();
    await _wait();
    platform.deck.editDelay = const Duration(milliseconds: 40);
    // The insert waits its turn behind an append still on its way.
    final edits = [
      audio.appendWindow([_source('next')]),
      audio.insertWindowAt(0, _source('before')),
      audio.dropWindowAfter('now'),
    ];
    await Future.wait(edits);
    await _wait();
    expect(audio.windowTrackIds, ['before', 'now']);
    expect(audio.currentWindowId, 'now');
  });

  test('a new window meanwhile does not get the old one\'s song', () async {
    mockAudioChannels();
    final platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    final audio = AudioService();
    addTearDown(audio.dispose);

    audio.playSources([_source('now')]).ignore();
    await _wait();
    platform.deck.editDelay = const Duration(milliseconds: 40);
    final first = audio.insertWindowAt(0, _source('before'));
    final late = audio.insertWindowAt(0, _source('late'));
    await _wait(10);
    audio.playSources([_source('other')]).ignore();
    await first;
    await late;
    await _wait(120);
    expect(audio.windowTrackIds, ['other']);
    expect(audio.currentWindowId, 'other');
  });

  test('next pressed meanwhile goes to the next song', () async {
    mockAudioChannels();
    final platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    final audio = AudioService();
    addTearDown(audio.dispose);

    audio.playSources([_source('now')]).ignore();
    await _wait();
    platform.deck.editDelay = const Duration(milliseconds: 40);
    final inserted = audio.insertWindowAt(0, _source('before'));
    await _wait(10);
    expect(audio.hasNextInWindow, isFalse, reason: 'nothing follows yet');
    expect(audio.hasPreviousInWindow, isTrue);
    await inserted;
    await audio.appendWindow([_source('next')]);
    await _wait();

    final again = audio.insertWindowAt(0, _source('first'));
    await _wait(10);
    expect(audio.currentWindowId, 'now');
    await audio.seekToNextInWindow();
    await again;
    await _wait();
    expect(audio.currentWindowId, 'next');
  });

  test('a song put in front of the playing one is never named as playing',
      () async {
    mockAudioChannels();
    final platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    final audio = AudioService();
    addTearDown(audio.dispose);

    audio.playSources([_source('now')]).ignore();
    await _wait();
    final named = <String?>[];
    audio.windowIndexStream.listen(named.add);

    platform.deck.editDelay = const Duration(milliseconds: 40);
    final inserted = audio.insertWindowAt(0, _source('before'));
    await _wait(10);
    final appended = audio.appendWindow([_source('next')]);
    expect(audio.windowTrackIds.first, 'before');
    expect(audio.currentWindowId, 'now');
    expect(audio.windowIndex, 1);
    await inserted;
    await appended;
    await _wait();

    expect(audio.windowTrackIds, ['before', 'now', 'next']);
    expect(named.toSet(), {'now'});
    expect(audio.nextWindowTrackId, 'next');

    // Going back to it is a real change.
    await audio.seekToPreviousInWindow();
    await _wait();
    expect(named.last, 'before');
    expect(audio.currentWindowId, 'before');
  });
}
