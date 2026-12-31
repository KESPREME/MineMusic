import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/local_music_service.dart';

void main() {
  const path = '/storage/emulated/0/Music/song.mp3';

  test('a folder name is not an album', () {
    expect(knownAlbum('Music', path: path), 'Unknown Album');
    expect(knownAlbum('Music', path: path, trackNumber: 0), 'Unknown Album');
    expect(knownAlbum('<unknown>', path: path), 'Unknown Album');
    expect(knownAlbum(null, path: path), 'Unknown Album');
  });

  test('a tagged album is kept, in a folder of its own name too', () {
    expect(knownAlbum('Thriller', path: path), 'Thriller');
    expect(
      knownAlbum('Thriller', path: '/sdcard/Thriller/1.mp3', trackNumber: 1),
      'Thriller',
    );
  });

  test('an unknown artist reads as words', () {
    expect(knownArtist('<unknown>'), 'Unknown Artist');
    expect(knownArtist('Adele'), 'Adele');
  });
}
