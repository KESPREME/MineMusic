import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:music_streaming_app/services/saavn_service.dart';

void main() {
  group('SaavnService pure helpers', () {
    test('decryptMediaUrl round-trips DES-ECB with the Saavn key', () {
      // Encrypt a known saavncdn path with the same cipher parameters the
      // production code uses (DES-ECB, key '38346591', PKCS7). Our decrypt
      // must recover it exactly — proving mode/padding/key handling.
      final plaintext =
          'https://aac.saavncdn.com/999/abc123_96.mp4'; // decrypted form
      final encrypted = SaavnService.encryptForTest(plaintext);

      final decrypted = SaavnService.decryptMediaUrl(encrypted);
      expect(decrypted, plaintext);
    });

    test('buildStreamUrl swaps bitrate suffix to requested quality', () {
      expect(
        SaavnService.buildStreamUrl(
            'https://aac.saavncdn.com/999/abc_96.mp4', 320),
        'https://aac.saavncdn.com/999/abc_320.mp4',
      );
      expect(
        SaavnService.buildStreamUrl(
            'https://aac.saavncdn.com/999/abc_320.mp4', 160),
        'https://aac.saavncdn.com/999/abc_160.mp4',
      );
      // No suffix present → append before extension.
      expect(
        SaavnService.buildStreamUrl('https://aac.saavncdn.com/999/abc.mp4', 320),
        'https://aac.saavncdn.com/999/abc_320.mp4',
      );
    });

    test('isDurationWithinTolerance accepts ±3s and rejects outliers', () {
      expect(SaavnService.isDurationWithinTolerance(200000, 201000), isTrue);
      expect(SaavnService.isDurationWithinTolerance(200000, 197500), isTrue);
      expect(SaavnService.isDurationWithinTolerance(200000, 204000), isFalse);
      expect(SaavnService.isDurationWithinTolerance(200000, null), isTrue,
          reason: 'unknown duration must not reject a match');
      expect(SaavnService.isDurationWithinTolerance(null, 200000), isTrue);
    });
  });

  group('only the song asked for', () {
    /// A result as `search.getResults` sends it today.
    Map<String, dynamic> result(
      String title,
      List<String> artists, {
      int? seconds = 200,
      String album = 'Album',
      String id = 'x',
    }) =>
        {
          'id': id,
          'title': title,
          'subtitle': '${artists.join(', ')} - $album',
          'type': 'song',
          'language': 'english',
          'image': 'https://c.saavncdn.com/$id-150x150_50x50.jpg',
          'more_info': {
            'album': album,
            if (seconds != null) 'duration': '$seconds',
            '320kbps': 'true',
            'encrypted_media_url': 'ENC_$id',
            'artistMap': {
              'primary_artists': [
                for (final a in artists)
                  {'id': '1', 'name': a, 'role': 'primary_artists'},
              ],
              'featured_artists': <Object>[],
            },
          },
        };

    String? pick(
      Map<String, dynamic> candidate, {
      required String title,
      required String artist,
      int? durationMs = 200000,
    }) =>
        SaavnService.parseBestMatch(
          {
            'total': 1,
            'results': [candidate]
          },
          titleQuery: title,
          artistQuery: artist,
          targetDurationMs: durationMs,
        )?.encryptedMediaUrl;

    final accepted = <String, (Map<String, dynamic>, String, String)>{
      'the plain match': (
        result('Blinding Lights', ['The Weeknd']),
        'Blinding Lights',
        'The Weeknd'
      ),
      'case, accents and punctuation': (
        result('Senorita', ['Shawn Mendes', 'Camila Cabello']),
        'Señorita!',
        'shawn mendes'
      ),
      'featured artists named in one title only': (
        result('Stay (feat. Justin Bieber)', ['The Kid LAROI']),
        'Stay',
        'The Kid LAROI, Justin Bieber'
      ),
      'a remaster of it': (
        result('Here Comes The Sun - Remastered 2009', ['The Beatles']),
        'Here Comes The Sun',
        'Beatles'
      ),
      'a film it is from, with entities': (
        result('Kesariya (From &quot;Brahmastra&quot;)',
            ['Pritam', 'Arijit Singh']),
        'Kesariya',
        'Arijit Singh'
      ),
      'a duo with an ampersand': (
        result('The Boxer', ['Simon & Garfunkel']),
        'The Boxer',
        'Simon & Garfunkel'
      ),
      'a row carrying album and length': (
        result('Numb', ['Linkin Park']),
        'Numb',
        'Linkin Park, Meteora, 3:07'
      ),
      'a Devanagari title': (
        result('तुम ही हो', ['अरिजीत सिंह']),
        'तुम ही हो',
        'अरिजीत सिंह'
      ),
      'a Japanese title': (
        result('夜に駆ける', ['YOASOBI']),
        '夜に駆ける',
        'YOASOBI'
      ),
      'the version that was asked for': (
        result('Creep (Live)', ['Radiohead']),
        'Creep (Live)',
        'Radiohead'
      ),
    };
    accepted.forEach((name, row) {
      test('accepted: $name', () {
        final (candidate, title, artist) = row;
        expect(pick(candidate, title: title, artist: artist), 'ENC_x');
      });
    });

    final refused = <String, (Map<String, dynamic>, String, String)>{
      'another title': (
        result('Save Your Tears', ['The Weeknd']),
        'Blinding Lights',
        'The Weeknd'
      ),
      'another artist with the same title': (
        result('Hello', ['Lionel Richie']),
        'Hello',
        'Adele'
      ),
      'a cover': (
        result('Hello (Cover)', ['Adele']),
        'Hello',
        'Adele'
      ),
      'a karaoke album under the same name': (
        result('Hello', ['Adele'], album: 'Karaoke Hits 2016'),
        'Hello',
        'Adele'
      ),
      'a tribute act': (
        result('Hello', ['Adele Tribute Band', 'Adele']),
        'Hello',
        'Adele'
      ),
      'a karaoke version dressed as a release note': (
        result('Hello (Original Karaoke Version)', ['Adele']),
        'Hello',
        'Adele'
      ),
      'a remix': (
        result('Blinding Lights (Remix)', ['The Weeknd']),
        'Blinding Lights',
        'The Weeknd'
      ),
      'a live take': (
        result('Creep (Live)', ['Radiohead']),
        'Creep',
        'Radiohead'
      ),
      'sped up': (
        result('Cruel Summer (Sped Up)', ['Taylor Swift']),
        'Cruel Summer',
        'Taylor Swift'
      ),
      'slowed': (
        result('Heat Waves - Slowed + Reverb', ['Glass Animals']),
        'Heat Waves',
        'Glass Animals'
      ),
      'the studio cut when a live one was asked': (
        result('Creep', ['Radiohead']),
        'Creep (Live)',
        'Radiohead'
      ),
      'another re-recording': (
        result("Style (Taylor's Version)", ['Taylor Swift']),
        'Style',
        'Taylor Swift'
      ),
    };
    refused.forEach((name, row) {
      test('refused: $name', () {
        final (candidate, title, artist) = row;
        expect(pick(candidate, title: title, artist: artist), isNull);
      });
    });

    test('refused: the same names at another length', () {
      expect(
          pick(result('Numb', ['Linkin Park'], seconds: 240),
              title: 'Numb', artist: 'Linkin Park'),
          isNull);
    });

    test('without a length the first artist must be there', () {
      final duet = result('Senorita', ['Camila Cabello'], seconds: null);
      expect(
          pick(duet, title: 'Senorita', artist: 'Shawn Mendes, Camila Cabello'),
          isNull);
      expect(
          pick(duet,
              title: 'Senorita',
              artist: 'Camila Cabello',
              durationMs: null),
          'ENC_x');
      expect(
          pick(result('Senorita', ['Camila Cabello']),
              title: 'Senorita',
              artist: 'Shawn Mendes, Camila Cabello',
              durationMs: null),
          isNull);
    });

    test('the first result that is the song wins over an earlier one that is not',
        () {
      final match = SaavnService.parseBestMatch(
        {
          'results': [
            result('Hello (Karaoke Version)', ['Adele'], id: 'karaoke'),
            result('Hello', ['Adele'], id: 'right'),
          ]
        },
        titleQuery: 'Hello',
        artistQuery: 'Adele',
        targetDurationMs: 200000,
      );
      expect(match!.id, 'right');
      expect(match.imageUrl, contains('500x500'));
    });

    test('the older field name is still read', () {
      final old = result('Hello', ['Adele']);
      old['moreInfo'] = old.remove('more_info');
      expect(pick(old, title: 'Hello', artist: 'Adele'), 'ENC_x');
    });

    test('a search answer becomes a playable link', () async {
      final encrypted = SaavnService.encryptForTest(
          'https://aac.saavncdn.com/1/abc_96.mp4');
      final candidate = result('Hello', ['Adele']);
      (candidate['more_info'] as Map)['encrypted_media_url'] = encrypted;
      final service = SaavnService(
          client: MockClient((_) async => http.Response(
              jsonEncode({
                'results': [candidate]
              }),
              200)));

      expect(
          await service.resolveStreamUrl(
              title: 'Hello', artist: 'Adele', targetDurationMs: 200000),
          'https://aac.saavncdn.com/1/abc_320.mp4');
    });
  });
}
