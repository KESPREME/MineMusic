// Apple's three public answers, made up.

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/services/artist_art/artist_art_service.dart';

const _cdn = 'https://is1-ssl.mzstatic.com';

/// An artist page as Apple serves it, cut to what is read.
String applePage({
  bool header = true,
  bool artwork = true,
  bool logo = true,
  String host = _cdn,
}) {
  Map<String, Object?> art(String path, int w, int h) => {
        'dictionary': {
          'url': '$host/image/thumb/$path.png/{w}x{h}{c}.{f}',
          'width': w,
          'height': h,
          'bgColor': '835739',
          'textColor1': 'f5f0ea',
          'keyColor': '102030',
        }
      };
  final data = {
    'data': [
      {
        'data': {
          'sections': [
            {
              'itemKind': header ? 'artistDetailHeader' : 'squareLockup',
              'items': [
                header
                    ? {
                        'title': 'Nova',
                        'artistLogo': logo ? art('l/logo', 2880, 720) : null,
                        'artwork': artwork ? art('p/photo', 2400, 1600) : null,
                        'colorBackdropArtwork': art('b/backdrop', 2400, 2400),
                      }
                    : {'title': 'An album'},
              ],
            },
          ],
        },
      },
    ],
  };
  return '<!doctype html><html><head><script type="application/json" '
      'id="serialized-server-data">${jsonEncode(data)}</script></head></html>';
}

class AppleArtist {
  const AppleArtist(this.id, this.name,
      {this.songs = const [], this.albums = const []});

  final int id;
  final String name;
  final List<String> songs;
  final List<String> albums;
}

class AppleFake {
  AppleFake({required this.artists});

  final List<AppleArtist> artists;
  final requests = <http.Request>[];
  String page = applePage();
  bool down = false;
  Future<void>? gate;

  int get searches => requests.where((r) => r.url.path == '/search').length;
  List<String> get lookups => [
        for (final r in requests)
          if (r.url.path == '/lookup') r.url.queryParameters['id']!
      ];
  List<String> get pages => [
        for (final r in requests)
          if (r.url.host == 'music.apple.com') r.url.path
      ];

  http.Client get client => MockClient((request) async {
        requests.add(request);
        await gate;
        if (down) throw const SocketException('down');
        http.Response ok(String body) => http.Response.bytes(
            utf8.encode(body), 200);
        final url = request.url;
        if (url.path == '/search') {
          return ok(jsonEncode({
            'results': [
              for (final a in artists)
                {
                  'artistName': a.name,
                  'artistId': a.id,
                  'artistLinkUrl':
                      'https://music.apple.com/us/artist/x/${a.id}?uo=4',
                },
            ],
          }));
        }
        if (url.path == '/lookup') {
          final a = artists
              .firstWhere((a) => '${a.id}' == url.queryParameters['id']);
          return ok(jsonEncode({
            'results': [
              {'wrapperType': 'artist', 'artistName': a.name},
              for (final s in a.songs) {'trackName': s},
              for (final s in a.albums) {'collectionName': s},
            ],
          }));
        }
        return ok(page);
      });

  ArtistArtService service({Directory? directory, DateTime Function()? now}) =>
      ArtistArtService(
          client: client, directory: () async => directory, now: now);
}
