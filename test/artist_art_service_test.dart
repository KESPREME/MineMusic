// The lookup of an artist's photo, logo and colours on Apple's public pages,
// against made-up answers: nothing here goes on the network.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/artist_art/artist_art.dart';
import 'package:music_streaming_app/services/artist_art/artist_art_parser.dart';
import 'package:music_streaming_app/services/artist_art/artist_art_service.dart';

import 'artist_art_fakes.dart';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('the page', () {
    test('every field', () {
      final art = parseArtistPage(_bytes(applePage()))!;
      expect(art.photoUrl(1200),
          'https://is1-ssl.mzstatic.com/image/thumb/p/photo.png/1200x800bb.jpg');
      expect(art.photoAspect, 1.5);
      expect(art.logoUrl(1200),
          'https://is1-ssl.mzstatic.com/image/thumb/l/logo.png/1200x300bb.png');
      expect(art.logoAspect, 4);
      expect(art.background, 0xFF835739);
      expect(art.textColor, 0xFFF5F0EA);
      expect(art.keyColor, 0xFF102030);
    });

    test('a photo is never asked for larger than it is', () {
      final art = parseArtistPage(_bytes(applePage()))!;
      expect(art.photoUrl(9000), contains('/2400x1600bb.jpg'));
      expect(art.photoUrl(600), contains('/600x400bb.jpg'));
    });

    test('no logo, and the other artwork when the first is null', () {
      final art = parseArtistPage(
          _bytes(applePage(logo: false, artwork: false)))!;
      expect(art.logoUrl(1200), isNull);
      expect(art.logoAspect, isNull);
      expect(art.photoUrl(1200), contains('/backdrop.png/'));
    });

    test('no header, broken JSON, no script: nothing', () {
      expect(parseArtistPage(_bytes(applePage(header: false))), isNull);
      expect(
          parseArtistPage(_bytes(
              '<script type="application/json" id="serialized-server-data">{"data":[</script>')),
          isNull);
      expect(parseArtistPage(_bytes('<html></html>')), isNull);
    });

    test('a picture from anywhere else is not taken', () {
      final art = parseArtistPage(
          _bytes(applePage(host: 'https://example.com', logo: false)));
      expect(art, isNull);
    });
  });

  group('matching', () {
    test('same name, two artists: the one with a song of theirs', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['Other Tune']),
        const AppleArtist(2, 'Nova', songs: ['Night Drive']),
      ]);
      final art = await apple.service().find('Nova', titles: ['Night Drive']);
      expect(art, isNotNull);
      expect(apple.pages, ['/us/artist/x/2']);
    });

    test('same name, one common title: the one with more of the songs',
        () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['Home', 'Other Tune']),
        const AppleArtist(2, 'Nova', songs: ['Home', 'Night Drive']),
      ]);
      await apple.service().find('Nova', titles: ['Home', 'Night Drive']);
      expect(apple.pages, ['/us/artist/x/2']);
    });

    test('same name, none with a song of theirs: no art', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['Other Tune']),
      ]);
      expect(await apple.service().find('Nova', titles: ['Night Drive']), isNull);
      expect(apple.pages, isEmpty);
    });

    test('accents, case and punctuation are folded', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Beyoncé', songs: ['Déjà Vu']),
      ]);
      expect(await apple.service().find('BEYONCE', titles: ['deja vu']),
          isNotNull);
      expect(foldName(r'KR$NA'), foldName('krsna'));
      expect(foldName('Jay-Z'), foldName('JAY Z'));
    });

    test('an edition of a title is the title, a feat. is no part of it',
        () async {
      for (final (theirs, ours) in [
        ('Currents (Deluxe Edition)', 'Currents'),
        ('Loner - Single', 'Loner'),
        ('Unforgettable (feat. Swae Lee)', 'Unforgettable'),
      ]) {
        final apple = AppleFake(artists: [
          AppleArtist(1, 'Nova', songs: [theirs]),
        ]);
        expect(await apple.service().find('Nova', titles: [ours]), isNotNull,
            reason: theirs);
      }
    });

    test('the album name counts too', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['A'], albums: ['Big Record']),
      ]);
      expect(await apple.service().find('Nova', titles: ['Big Record']),
          isNotNull);
    });

    test('a title everybody has proves nothing', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['Intro']),
        const AppleArtist(2, 'Nova', songs: ['Intro']),
      ]);
      expect(await apple.service().find('Nova', titles: ['Intro']), isNull);
    });

    test('no song known: only an exact name that nobody else has', () async {
      final one = AppleFake(artists: [const AppleArtist(1, 'Nova')]);
      expect(await one.service().find('nova'), isNotNull);
      expect(one.lookups, isEmpty);

      final two = AppleFake(
          artists: [const AppleArtist(1, 'Nova'), const AppleArtist(2, 'Nova')]);
      expect(await two.service().find('Nova'), isNull);

      final close = AppleFake(artists: [const AppleArtist(1, 'Nóva')]);
      expect(await close.service().find('Nova'), isNull);
    });

    test('a name that only resembles it is not asked about', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'French Montana and Rick Ross', songs: ['Song']),
      ]);
      expect(await apple.service().find('French Montana', titles: ['Song']),
          isNull);
      expect(apple.lookups, isEmpty);
    });

    test('nothing personal goes along', () async {
      final apple = AppleFake(artists: [const AppleArtist(1, 'Nova')]);
      await apple.service().find('Nova');
      for (final request in apple.requests) {
        expect(request.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('cookie')));
        expect(request.headers['user-agent'], startsWith('Mozilla/5.0'));
        expect(request.url.scheme, 'https');
      }
    });
  });

  group('answers kept', () {
    late Directory dir;
    late DateTime now;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('artist_art');
      now = DateTime(2026, 1, 1);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    ArtistArtService service(AppleFake apple) =>
        apple.service(directory: dir, now: () => now);

    test('found: a fortnight, on the phone as well', () async {
      final apple = AppleFake(artists: [const AppleArtist(1, 'Nova')]);
      final first = service(apple);
      await first.find('Nova');
      final asked = apple.requests.length;
      await first.find('Nova');
      expect(apple.requests.length, asked, reason: 'from memory');
      expect(first.peek('Nova'), isNotNull);

      now = now.add(const Duration(days: 13));
      final art = await service(apple).find('Nova');
      expect(art!.photoUrl(1200), contains('mzstatic'));
      expect(apple.requests.length, asked, reason: 'from disk');

      now = now.add(const Duration(days: 2));
      await service(apple).find('Nova');
      expect(apple.requests.length, greaterThan(asked));
    });

    test('none found: two days', () async {
      final apple = AppleFake(artists: const []);
      await service(apple).find('Nova');
      now = now.add(const Duration(days: 1));
      expect(await service(apple).find('Nova'), isNull);
      expect(apple.requests.length, 1);
      now = now.add(const Duration(days: 2));
      await service(apple).find('Nova');
      expect(apple.requests.length, 2);
    });

    test('a "none" given without any song is asked again once songs are known',
        () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['Night Drive']),
        const AppleArtist(2, 'Nova'),
      ]);
      final s = service(apple);
      expect(await s.find('Nova'), isNull);
      expect(await s.find('Nova', titles: ['Night Drive']), isNotNull);
    });

    test('a network failure is not kept', () async {
      final apple = AppleFake(artists: [const AppleArtist(1, 'Nova')])
        ..down = true;
      final s = service(apple);
      expect(await s.find('Nova'), isNull);
      apple.down = false;
      expect(await s.find('Nova'), isNotNull);
    });

    test('a page too large is not read, and is not asked for again', () async {
      final apple = AppleFake(artists: [const AppleArtist(1, 'Nova')])
        ..page = 'x' * 3000000;
      final s = service(apple);
      expect(await s.find('Nova'), isNull);
      final asked = apple.requests.length;
      expect(await s.find('Nova'), isNull);
      expect(apple.requests.length, asked);
    });

    test('two channels of one name are two answers', () async {
      final apple = AppleFake(artists: [
        const AppleArtist(1, 'Nova', songs: ['One']),
        const AppleArtist(2, 'Nova', songs: ['Two']),
      ]);
      final s = service(apple);
      await s.find('Nova', channelId: 'UCa', titles: ['One']);
      await s.find('Nova', channelId: 'UCb', titles: ['Two']);
      expect(apple.pages, ['/us/artist/x/1', '/us/artist/x/2']);
    });

    test('at most thirty in memory', () async {
      final apple = AppleFake(artists: const []);
      final s = apple.service();
      for (var i = 0; i < 31; i++) {
        await s.find('Artist $i');
      }
      expect(s.kept, 30);
    });
  });

  test('one request for two callers', () async {
    final gate = Completer<void>();
    final apple = AppleFake(artists: [const AppleArtist(1, 'Nova')])
      ..gate = gate.future;
    final s = apple.service();
    final a = s.find('Nova');
    final b = s.find('Nova');
    gate.complete();
    expect(await a, same(await b));
    expect(apple.searches, 1);
  });

  test('an answer that never comes is given up on', () async {
    final s = ArtistArtService(
      client: MockClient((_) => Completer<http.Response>().future),
      directory: () async => null,
      timeout: const Duration(milliseconds: 50),
    );
    expect(await s.find('Nova'), isNull);
  });

  test('a kept answer survives the trip through JSON', () {
    final art = parseArtistPage(_bytes(applePage()))!;
    final back = ArtistArt.fromJson(
        jsonDecode(jsonEncode(art.toJson())) as Map<String, dynamic>)!;
    expect(back.toJson(), art.toJson());
  });
}
