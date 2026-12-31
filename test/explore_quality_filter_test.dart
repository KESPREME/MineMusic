import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';

const _atv = MusicQualityFilter.atv;
const _omv = MusicQualityFilter.omv;
const _ugc = MusicQualityFilter.ugc;
const _episode = MusicQualityFilter.podcast;
const _official = MusicQualityFilter.officialSource;

Track _t(
  String title, {
  String artist = 'Some Artist',
  String? type,
  bool? channel,
  int? seconds = 200,
  String album = '',
  String art = 'https://img/cover.jpg',
  String id = 'abcdefghijk',
}) =>
    Track(
      id: id,
      trackName: title,
      artistName: artist,
      albumName: album,
      previewUrl: '',
      albumArt: art,
      videoType: type,
      artistChannel: channel,
      durationMs: seconds == null ? null : seconds * 1000,
    );

void main() {
  const filter = MusicQualityFilter();

  final kept = <String, Track>{
    'release audio': _t('Blinding Lights', type: _atv, album: 'After Hours'),
    'official video from the artist': _t('Starboy ft. Daft Punk (Official Video)',
        type: _omv, channel: true),
    'official source upload': _t('Bhojpuri Song', type: _official),
    'no type, from a chart': _t('Kesariya'),
    'no duration': _t('Espresso', seconds: null),
    'one minute': _t('Intro', seconds: 60),
    'ten minutes': _t('Echoes', seconds: 600),
    'Cover Me Up': _t('Cover Me Up', artist: 'Jason Isbell'),
    'Trailer Trash': _t('Trailer Trash', artist: 'Modest Mouse'),
    'Trailer for Sale or Rent': _t('Trailer for Sale or Rent'),
    'Chain Reaction': _t('Chain Reaction', artist: 'Diana Ross'),
    'a song called Reaction': _t('Reaction'),
    'Reaction, release audio': _t('Reaction', type: _atv, album: 'Reaction'),
    'Interlude': _t('Interlude', seconds: 95),
    'Live Forever': _t('Live Forever', artist: 'Oasis'),
    'official remix': _t('KALYANI (Remix) (feat. Shreya Ghoshal)',
        type: _omv, channel: true),
    'live album track': _t('Fix You (Live in Buenos Aires)',
        type: _atv, album: 'Live in Buenos Aires'),
    'Karaoke, the Drake song': _t('Karaoke', artist: 'Drake'),
    'Jukebox Hero': _t('Jukebox Hero', artist: 'Foreigner'),
    'Nonstop': _t('Nonstop', artist: 'Drake'),
    'Slow Down': _t('Slow Down', artist: 'Selena Gomez'),
    'Sped Up Heartbeat': _t('Heart Speeds Up'),
    'Status': _t('Status', artist: 'Jubin'),
    'Teenage Dream': _t('Teenage Dream'),
    'Under Cover of Darkness': _t('Under Cover of Darkness'),
    'Video Killed the Radio Star': _t('Video Killed the Radio Star'),
    'Lyrics to Go': _t('Lyrics to Go'),
    '24 Hours': _t('24 Hours'),
    'mashup on a release': _t('Mashup', type: _atv, album: 'Mashups'),
    'official lyric video': _t('Heat Waves (Official Lyric Video)',
        type: _omv, channel: true),
    'a label lyric video': _t('Tainted Love (Lyric Video)',
        artist: 'Soft Cell', type: _omv, channel: true),
    'a song called Promo': _t('Promo'),
    'lyrics note on release audio':
        _t('Sahiba (Lyrics)', type: _atv, album: 'Sahiba'),
    'Hindi title': _t('कितना प्यारा है यह चेहरा', artist: 'Alka Yagnik'),
    'Korean title': _t('르세라핌', artist: 'LE SSERAFIM'),
    'label song filed as an episode': _t('Chaleya',
        artist: 'Arijit Singh', type: _episode, channel: true, seconds: 188),
    'featured and many artists':
        _t('Deva Deva (From "Brahmastra")', artist: 'Arijit Singh, Pritam'),
    'id that starts like a playlist': _t('Song', id: 'PLq8_Xy-12A'),
    'id that starts like a channel': _t('Song', id: 'UCq8_Xy-12A'),
  };

  final rejected = <String, (Track, String)>{
    'user upload': (_t('Tu Hain Toh | Film | Cast', type: _ugc), 'ugc'),
    'teaser filed as upload': (
      _t('SPIRIT Pre-Teaser (Telugu): Rendu Hrudayalu | Prabhas', type: _ugc),
      'ugc'
    ),
    'video from a user channel': (
      _t('Emraan Hashmi Mashup - DJ Yogii', type: _omv, channel: false),
      'user-upload'
    ),
    'talk episode': (
      _t('The Long Talk', type: _episode, channel: false),
      'podcast'
    ),
    'episode with a number': (
      _t('Ep. 12: Touring', type: _episode, channel: true),
      'podcast'
    ),
    'long episode': (
      _t('Evening Chat', type: _episode, channel: true, seconds: 540),
      'podcast'
    ),
    'episode of unknown length': (
      _t('Purple Rain', type: _episode, channel: true, seconds: null),
      'podcast'
    ),
    'hour-long mix': (_t('Lofi Beats', seconds: 3600), 'length'),
    'over ten minutes': (_t('Long One', seconds: 601), 'length'),
    'a short': (_t('Hook', seconds: 30), 'length'),
    'reaction video': (_t('Blinding Lights REACTION | first time'), 'not-music'),
    'reacts to': (_t('Vocal coach reacts to Adele'), 'not-music'),
    'tutorial': (_t('Blinding Lights Piano Tutorial'), 'not-music'),
    'how to play': (_t('How To Play Wonderwall'), 'not-music'),
    'official trailer': (_t('Jawan | Official Trailer'), 'not-music'),
    'teaser': (_t('SPIRIT Pre-Teaser (Telugu)'), 'not-music'),
    'promo clip': (
      _t('Daddy Cool - KING Version (Promo)', type: _omv, channel: true),
      'not-music'
    ),
    'song promo': (_t('Kesariya Song Promo'), 'not-music'),
    'uploader lyric video': (
      _t('Perfect Lyric Video | Ed', type: _omv, channel: true),
      'lyric-upload'
    ),
    'interview': (_t('Interview with Dua Lipa'), 'not-music'),
    'vlog': (_t('Studio Vlog 4'), 'not-music'),
    'gameplay': (_t('Elden Ring Gameplay'), 'not-music'),
    'behind the scenes': (_t('Kesariya Behind The Scenes'), 'not-music'),
    'full movie': (_t('Sholay Full Movie'), 'not-music'),
    'cover by': (_t('Perfect - cover by Jane'), 'not-music'),
    'bracketed cover': (_t('Perfect (Acoustic Cover)'), 'not-music'),
    'upload mashup': (
      _t('Husn x Choo Lo | Viral Mashup', type: _omv, channel: true),
      'not-music'
    ),
    'lyrics video upload': (_t('Perfect (Lyrics)'), 'lyric-upload'),
    'with lyrics': (
      _t('Channa Mereya with lyrics', type: _omv, channel: true),
      'lyric-upload'
    ),
    'lyrical upload': (_t('Aadat - Lyrical Video | Atif'), 'lyric-upload'),
    'karaoke version': (_t('Perfect (Karaoke Version)'), 'variant'),
    'karaoke on a release': (
      _t('Perfect - Karaoke', type: _atv, album: 'Karaoke Hits'),
      'variant'
    ),
    'karaoke maker': (_t('Perfect', artist: 'Sing King Karaoke'), 'variant'),
    '8D': (_t('Blinding Lights (8D Audio)'), 'variant'),
    'slowed and reverb': (
      _t('Sunflower (slowed + reverb)', type: _atv, album: 'Sunflower'),
      'variant'
    ),
    'sped up': (_t('Escapism - Sped Up', type: _atv, album: 'x'), 'variant'),
    'nightcore': (_t('Angel With A Shotgun (Nightcore)'), 'variant'),
    'bass boosted': (_t('Sicko Mode [Bass Boosted]'), 'variant'),
    'ringtone': (_t('Kesariya Ringtone'), 'variant'),
    'whatsapp status': (_t('Sad Song WhatsApp Status'), 'variant'),
    'hashtag short': (_t('This drop #shorts'), 'variant'),
    'jukebox': (_t('Arijit Singh Hits | Audio Jukebox'), 'variant'),
    'full album': (_t('Thriller Full Album'), 'variant'),
    'nonstop mashup': (_t('Nonstop Party Mashup 2026'), 'variant'),
    'top 100': (_t('Top 100 Hindi Songs'), 'variant'),
    'one hour loop': (_t('Fur Elise [1 Hour]', seconds: null), 'variant'),
    'no artist': (_t('Song', artist: ''), 'junk-artist'),
    'unknown artist': (_t('Song', artist: 'Unknown Artist'), 'junk-artist'),
    'various uploads': (_t('Song', artist: 'Various uploads'), 'junk-artist'),
    'views as artist': (_t('Song', artist: '1.2M views'), 'junk-artist'),
    'topic only': (_t('Song', artist: 'Topic'), 'junk-artist'),
    'no cover': (_t('Song', art: ''), 'no-cover'),
    'no title': (_t(''), 'no-title'),
    'an album id': (_t('Album', id: 'MPREb_1234567'), 'not-a-song'),
    'a local file': (_t('Song', id: '/sdcard/song.mp3'), 'not-a-song'),
  };

  test('the table is a real one', () {
    expect(kept.length + rejected.length, greaterThanOrEqualTo(60));
  });

  for (final entry in kept.entries) {
    test('keeps ${entry.key}', () {
      expect(filter.rejection(entry.value), isNull);
    });
  }

  for (final entry in rejected.entries) {
    test('rejects ${entry.key}', () {
      final (track, why) = entry.value;
      expect(filter.rejection(track), why);
    });
  }

  test('a Home shelf keeps a song that has no cover', () {
    const shelf = MusicQualityFilter(requireCover: false);
    expect(shelf.accepts(_t('Song', art: '')), isTrue);
    expect(shelf.rejection(_t('Jawan | Official Trailer', art: '')), 'not-music');
  });

  group('one song, several uploads', () {
    test('video and audio share a key; a remix does not', () {
      final audio = _t('Tides', artist: 'Ann', type: _atv);
      expect(
          MusicQualityFilter.songKey(
              _t('Ann - Tides (Official Music Video)', artist: 'Ann')),
          MusicQualityFilter.songKey(audio));
      expect(MusicQualityFilter.songKey(_t('Tides (feat. Bo)', artist: 'Ann, Bo')),
          MusicQualityFilter.songKey(audio));
      expect(MusicQualityFilter.songKey(_t('Tides (Remix)', artist: 'Ann')),
          isNot(MusicQualityFilter.songKey(audio)));
      expect(MusicQualityFilter.songKey(_t('Tides', artist: 'Other')),
          isNot(MusicQualityFilter.songKey(audio)));
    });

    test('release audio outranks the video', () {
      expect(MusicQualityFilter.versionRank(_t('x', type: _atv)),
          greaterThan(MusicQualityFilter.versionRank(_t('x', type: _omv))));
      expect(MusicQualityFilter.versionRank(_t('x', type: _omv)),
          greaterThan(MusicQualityFilter.versionRank(_t('x'))));
    });

    test('other scripts keep their vowel signs', () {
      expect(MusicQualityFilter.songKey(_t('दिल', artist: 'A')),
          isNot(MusicQualityFilter.songKey(_t('दल', artist: 'A'))));
    });
  });
}
