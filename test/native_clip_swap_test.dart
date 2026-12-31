// Swapping the next item for its clipped copy (a native mix) through the real AudioService and the
// real just_audio player, over a platform with no audio in it.

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/services/audio_service.dart';

import 'support/fake_just_audio.dart';

IndexedAudioSource _source(String id) =>
    AudioSource.uri(Uri.parse('https://x/$id'), tag: MediaItem(id: id, title: id));

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudio platform;
  late AudioService audio;

  /// What the transition engine is told follows the playing song, at every change of the window.
  late List<String?> nextSeen;

  setUp(() async {
    mockAudioChannels();
    platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    audio = AudioService(nativeMix: true);
    await audio.playSources([_source('a'), _source('b'), _source('c')], initialIndex: 0);
    await _settle();
    nextSeen = [];
    platform.deck.playbackEventMessageStream.listen((_) => nextSeen.add(audio.nextWindowTrackId));
  });

  tearDown(() => audio.dispose());

  Future<bool> clip({int ms = 9000}) => audio.clipNextForNativeMix(
      nextId: 'b', file: '', start: Duration(milliseconds: ms), streamed: true);

  test('the window never loses its next song while the copy goes in or out', () async {
    expect(await clip(), isTrue);
    await _settle();
    expect(platform.deck.uris, ['https://x/a', 'https://x/b', 'https://x/c'], reason: 'one copy of b');
    await audio.restoreNextAfterNativeMix();
    await _settle();
    expect(platform.deck.uris, ['https://x/a', 'https://x/b', 'https://x/c']);

    expect(nextSeen, isNotEmpty);
    expect(nextSeen.toSet(), {'b'},
        reason: 'the engine reads another next song as a queue edit and abandons the mix it just armed');
  });

  test('a mix armed again while the last one is being taken back still gets its copy', () async {
    expect(await clip(), isTrue);
    final undone = audio.restoreNextAfterNativeMix(); // not awaited, as the engine does it
    final again = clip(ms: 12000);
    await undone;
    expect(await again, isTrue);
    await _settle();
    expect(platform.deck.uris, ['https://x/a', 'https://x/b', 'https://x/c']);
    expect(nextSeen.toSet(), {'b'});
  });

  test('dropping what follows takes the copy along, and nothing puts it back', () async {
    expect(await clip(), isTrue);
    await audio.dropWindowAfter('a');
    await audio.restoreNextAfterNativeMix();
    await _settle();
    expect(platform.deck.uris, ['https://x/a']);
    expect(audio.hasNextInWindow, isFalse);
  });

  test('dropping what follows a later song keeps everything up to it', () async {
    await audio.dropWindowAfter('b');
    await _settle();
    expect(platform.deck.uris, ['https://x/a', 'https://x/b']);
    expect(platform.deck.index, 0, reason: 'the playing song is not touched');
  });

  test('a next item that is not the expected song is left alone', () async {
    expect(
        await audio.clipNextForNativeMix(
            nextId: 'z', file: '', start: const Duration(seconds: 9), streamed: true),
        isFalse);
    expect(platform.deck.uris, ['https://x/a', 'https://x/b', 'https://x/c']);
  });

  test('a skip while the copy is on its way out lands on the next song, not the one after', () async {
    expect(await clip(), isTrue);
    await _settle();
    platform.deck.editDelay = const Duration(milliseconds: 20);
    final undone = audio.restoreNextAfterNativeMix(); // the engine takes the mix back...
    await Future<void>.delayed(Duration.zero); // ...and the edit is under way
    await audio.seekToNextInWindow();
    await undone;
    await _settle();
    expect(platform.deck.uris, ['https://x/a', 'https://x/b', 'https://x/c']);
    expect(platform.deck.uris[platform.deck.index], 'https://x/b');
  });
}
