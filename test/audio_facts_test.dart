// The quality line of the song's info: what the file or link says, or nothing.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/utils/audio_facts.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';

List<int> _text(String s) => s.codeUnits;
List<int> _be(int n, int bytes) =>
    [for (var i = bytes - 1; i >= 0; i--) n >> (8 * i) & 0xFF];
List<int> _box(String name, List<int> body) =>
    [..._be(body.length + 8, 4), ..._text(name), ...body];
List<int> _stsd(String format) =>
    _box('stsd', [..._be(0, 4), ..._be(1, 4), ..._box(format, _be(0, 8))]);

void main() {
  group('a link', () {
    const host = 'https://rr1---sn-x.googlevideo.com/videoplayback';
    test('from YouTube gives its format and real average', () {
      final facts =
          AudioFacts.fromUrl('$host?itag=251&clen=3525000&dur=200.0')!;
      expect(facts.label, 'Opus \u00b7 141 kbps');
      expect(facts.lossless, isFalse);
      expect(AudioFacts.fromUrl('$host?itag=140')!.label, 'AAC');
    });

    test('from Saavn gives the rate in its name', () {
      expect(AudioFacts.fromUrl('https://aac.saavncdn.com/1/ab_320.mp4')!.label,
          'AAC \u00b7 320 kbps');
    });

    test('that says nothing is not guessed at', () {
      for (final url in [
        '$host?clen=1&dur=1',
        '$host?itag=18&clen=3525000&dur=200',
        'https://aac.saavncdn.com/1/ab.mp4',
        'https://example.com/song_320.mp4?itag=251',
        'https://notgooglevideo.com/?itag=251',
        '',
      ]) {
        expect(AudioFacts.fromUrl(url), isNull, reason: url);
      }
    });
  });

  group('a file', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('facts'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<AudioFacts?> read(List<int> bytes, [int seconds = 10]) async {
      final file = File('${dir.path}/song.m4a')..writeAsBytesSync(bytes);
      return AudioFacts.ofFile(file.path, length: Duration(seconds: seconds));
    }

    test('in MP4 counts its sound and not its cover', () async {
      final sound = _box('mdat', List.filled(160000, 0));
      final cover = _box('udta', List.filled(500000, 7));
      expect(
          (await read([
            ..._box('ftyp', _text('M4A 0000')),
            ..._box('moov', [..._stsd('mp4a'), ...cover]),
            ...sound,
            ...sound,
          ]))!
              .label,
          'AAC \u00b7 256 kbps');
      final alac = (await read([
        ..._box('ftyp', _text('M4A 0000')),
        ...sound,
        ..._box('moov', _stsd('alac')),
      ]))!;
      expect(alac.label, 'ALAC \u00b7 Lossless \u00b7 128 kbps');
    });

    test('with pictures as well says nothing', () async {
      expect(
          await read([
            ..._box('ftyp', _text('isom0000')),
            ..._box('moov', [..._stsd('avc1'), ..._stsd('mp4a')]),
          ]),
          isNull);
    });

    test('in MP3 leaves its tag out', () async {
      expect(
          (await read([
            ..._text('ID3'), 3, 0, 0, 0, 0, 0x7F, 0x7F, //
            ...List.filled(16383, 1),
            0xFF, 0xFB, 0x90, 0x00, ...List.filled(399996, 0),
          ]))!
              .label,
          'MP3 \u00b7 320 kbps');
    });

    test('in FLAC is lossless, by its own length', () async {
      final info = Uint8List(34);
      // 44100 Hz, 441000 samples: ten seconds.
      info.setAll(10, [0x0A, 0xC4, 0x42, 0xF0, ..._be(441000, 4)]);
      expect(
          (await read([
            ..._text('fLaC'),
            0, ..._be(34, 3), ...info, //
            0x86, ..._be(90000, 3), ...List.filled(90000, 0),
            ...List.filled(1000000, 0),
          ], 99))!
              .label,
          'FLAC \u00b7 Lossless \u00b7 800 kbps');
    });

    test('in WebM is Opus; in Ogg its rate is not known', () async {
      expect(
          (await read([
            0x1A, 0x45, 0xDF, 0xA3, ..._text('webm...A_OPUS'), //
            ...List.filled(174983, 0),
          ]))!
              .label,
          'Opus \u00b7 140 kbps');
      expect(
          (await read([..._text('OggS'), ...List.filled(24, 0), ..._text('OpusHead'), ...List.filled(99, 0)]))!
              .label,
          'Opus');
    });

    test('in WAV is lossless only when its samples are plain', () async {
      List<int> le(int n, int bytes) => _be(n, bytes).reversed.toList();
      List<int> wav(int format) => [
            ..._text('RIFF'), ...le(99, 4), ..._text('WAVE'),
            ..._text('fmt '), ...le(16, 4), //
            ...le(format, 2), ...le(2, 2), ...le(44100, 4), ...le(176400, 4),
            ...le(4, 2), ...le(16, 2),
          ];
      expect((await read(wav(1)))!.label, 'WAV \u00b7 Lossless \u00b7 1411 kbps');
      expect(await read(wav(17)), isNull);
    });

    test('of anything else, empty or missing says nothing', () async {
      expect(await read(List.filled(500, 65)), isNull);
      expect(await read([]), isNull);
      expect(await AudioFacts.ofFile('${dir.path}/none'), isNull);
    });
  });

  testWidgets('Glass shows the line only when it is known', (tester) async {
    final track = Track(
        id: 'a',
        trackName: 'Song',
        artistName: 'Artist',
        albumName: 'Album',
        albumArtUrl: '',
        previewUrl: '');
    Future<void> show(AudioFacts? facts) => tester
        .pumpWidget(MaterialApp(
            home: SongInfoDialog(
                key: UniqueKey(), track: track, facts: Future.value(facts))))
        .then((_) => tester.pump());
    await show(null);
    expect(find.text('Album'), findsWidgets);
    expect(find.text('Quality'), findsNothing);
    expect(find.textContaining('Lossless'), findsNothing);
    await show(const AudioFacts('AAC', kbps: 128));
    expect(find.text('AAC \u00b7 128 kbps'), findsOneWidget);
  });
}
