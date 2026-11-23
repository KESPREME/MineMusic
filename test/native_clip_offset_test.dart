import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/services/audio_service.dart';

/// The song's clock when a native mix has resumed it: the item that follows a mix is clipped to
/// start where the renderer left the song, so the player's own position is that much behind the
/// song's. AudioService adds the clip start back to every position and duration it publishes, and
/// takes it off every seek. Without the flag nothing of that exists.
void main() {
  // AudioService constructs a real AudioPlayer, which touches method channels.
  TestWidgetsFlutterBinding.ensureInitialized();

  const tag = MediaItem(id: 'b', title: 'B');
  final plain = AudioSource.uri(Uri.parse('https://example.com/a.m4a'), tag: const MediaItem(id: 'a', title: 'A'));
  final clipped = ClippingAudioSource(
    child: AudioSource.file('/music/b.m4a'),
    start: const Duration(milliseconds: 9123, microseconds: 400),
    tag: tag,
  );

  test('only a clipped item has an offset, and it is the clip start', () {
    final seq = <IndexedAudioSource>[plain, clipped, plain];
    expect(clipOffsetOfSequence(seq, 0), Duration.zero);
    expect(clipOffsetOfSequence(seq, 1), const Duration(milliseconds: 9123, microseconds: 400));
    expect(clipOffsetOfSequence(seq, 2), Duration.zero);
  });

  test('a clip with no start, a missing index and an empty window have none', () {
    final noStart = ClippingAudioSource(child: AudioSource.file('/x.m4a'), tag: tag);
    expect(clipOffsetOfSequence(<IndexedAudioSource>[noStart], 0), Duration.zero);
    expect(clipOffsetOfSequence(<IndexedAudioSource>[clipped], null), Duration.zero);
    expect(clipOffsetOfSequence(<IndexedAudioSource>[clipped], -1), Duration.zero);
    expect(clipOffsetOfSequence(<IndexedAudioSource>[clipped], 1), Duration.zero);
    expect(clipOffsetOfSequence(const <IndexedAudioSource>[], 0), Duration.zero);
  });

  group('AudioService without the flag', () {
    test('has no native mix: nothing is clipped, nothing is restored', () async {
      final svc = AudioService(nativeMix: false);
      addTearDown(svc.dispose);
      expect(svc.nativeMix, isFalse);
      expect(await svc.clipNextForNativeMix(nextId: 'b', file: '/music/b.m4a', start: const Duration(seconds: 9)), isFalse);
      await svc.restoreNextAfterNativeMix(); // a no-op, not an error
      expect(svc.activePosition, Duration.zero);
      expect(svc.activeDuration, isNull);
    });
  });

  group('AudioService with the flag', () {
    test('refuses to clip a window that has no next item', () async {
      final svc = AudioService(nativeMix: true);
      addTearDown(svc.dispose);
      expect(svc.nativeMix, isTrue);
      expect(await svc.clipNextForNativeMix(nextId: 'b', file: '/music/b.m4a', start: const Duration(seconds: 9)), isFalse);
      await svc.restoreNextAfterNativeMix();
    });
  });
}
