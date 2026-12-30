import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What is known for certain about how a song is encoded. Read from the file
/// or from the link it plays from; anything that cannot be told is null.
class AudioFacts {
  const AudioFacts(this.codec, {this.kbps, this.lossless = false});

  final String codec;

  /// The average over the song.
  final int? kbps;
  final bool lossless;

  /// One line for the listener, such as "Opus · 141 kbps".
  String get label => [
        codec,
        if (lossless) 'Lossless',
        if (kbps != null) '$kbps kbps',
      ].join(' \u00b7 ');

  /// YouTube's formats that hold sound alone.
  static const Map<String, String> _itags = {
    '139': 'AAC', '140': 'AAC', '141': 'AAC', //
    '249': 'Opus', '250': 'Opus', '251': 'Opus', '774': 'Opus',
    '171': 'Vorbis', '172': 'Vorbis',
  };

  /// What a stream link says about itself.
  static AudioFacts? fromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (_isHost(uri, 'googlevideo.com')) {
      final query = uri.queryParameters;
      final codec = _itags[query['itag']];
      if (codec == null) return null;
      final bytes = int.tryParse(query['clen'] ?? '');
      final seconds = double.tryParse(query['dur'] ?? '');
      return AudioFacts(codec,
          kbps: bytes == null || seconds == null ? null : _rate(bytes, seconds));
    }
    if (_isHost(uri, 'saavncdn.com')) {
      final rate = RegExp(r'_(\d{2,3})\.mp4$').firstMatch(uri.path)?.group(1);
      return rate == null ? null : AudioFacts('AAC', kbps: int.parse(rate));
    }
    return null;
  }

  static bool _isHost(Uri uri, String domain) =>
      uri.host == domain || uri.host.endsWith('.$domain');

  static int? _rate(int bytes, double seconds) {
    if (bytes <= 0 || !seconds.isFinite || seconds <= 0) return null;
    final kbps = (bytes * 8 / seconds / 1000).round();
    return kbps > 0 ? kbps : null;
  }

  /// What the file at [path] holds. The bitrate leaves out covers and tags
  /// where their size is known, and is left out itself where it is not.
  static Future<AudioFacts?> ofFile(String path, {Duration? length}) async {
    RandomAccessFile? file;
    try {
      file = await File(path).open();
      final reader = _Reader(file, await file.length());
      return await _read(
          reader, length == null ? 0 : length.inMilliseconds / 1000);
    } catch (_) {
      return null;
    } finally {
      try {
        await file?.close();
      } catch (_) {}
    }
  }

  static Future<AudioFacts?> _read(_Reader file, double seconds) async {
    var start = 0;
    var head = await file.at(0, 12);
    if (_is(head, 0, 'ID3') && head.length >= 10) {
      final size = head[6] << 21 | head[7] << 14 | head[8] << 7 | head[9];
      start = 10 + size + (head[5] & 0x10 != 0 ? 10 : 0);
      head = await file.at(start, 12);
    }
    if (head.length < 12) return null;
    if (_is(head, 0, 'fLaC')) return _flac(file, start);
    if (_is(head, 0, 'RIFF') && _is(head, 8, 'WAVE')) return _wav(file);
    if (_is(head, 4, 'ftyp')) return _mp4(file, seconds);
    if (_is(head, 0, 'OggS')) {
      final page = latin1.decode(await file.at(start, 256));
      if (page.contains('OpusHead')) return const AudioFacts('Opus');
      if (page.contains('\u0001vorbis')) return const AudioFacts('Vorbis');
      if (page.contains('\u007fFLAC')) {
        return const AudioFacts('FLAC', lossless: true);
      }
      return null;
    }
    if (head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF) {
      final text = latin1.decode(await file.at(0, 8192));
      final codec = text.contains('A_OPUS')
          ? 'Opus'
          : text.contains('A_VORBIS')
              ? 'Vorbis'
              : null;
      if (codec == null || text.contains('V_VP') || text.contains('V_AV1')) {
        return null;
      }
      return AudioFacts(codec, kbps: _rate(file.length, seconds));
    }
    // A frame: eleven set bits, then the layer. Layer 0 is raw AAC.
    if (head[0] == 0xFF && head[1] & 0xE0 == 0xE0) {
      final kbps = _rate(file.length - start, seconds);
      if (head[1] & 0xF6 == 0xF0) return AudioFacts('AAC', kbps: kbps);
      if (head[1] & 0x06 == 0x02) return AudioFacts('MP3', kbps: kbps);
    }
    return null;
  }

  static Future<AudioFacts> _flac(_Reader file, int start) async {
    var at = start + 4;
    var seconds = 0.0;
    for (var i = 0; i < 64; i++) {
      final block = await file.at(at, 4);
      if (block.length < 4) break;
      final size = block[1] << 16 | block[2] << 8 | block[3];
      if (block[0] & 0x7F == 0 && size >= 18) {
        final info = await file.at(at + 4, 18);
        final rate = info[10] << 12 | info[11] << 4 | info[12] >> 4;
        final samples = (info[13] & 0x0F) * 0x100000000 +
            (info[14] << 24 | info[15] << 16 | info[16] << 8 | info[17]);
        if (rate > 0) seconds = samples / rate;
      }
      at += 4 + size;
      if (block[0] & 0x80 != 0) {
        return AudioFacts('FLAC',
            lossless: true, kbps: _rate(file.length - at, seconds));
      }
    }
    return const AudioFacts('FLAC', lossless: true);
  }

  static Future<AudioFacts?> _wav(_Reader file) async {
    var at = 12;
    for (var i = 0; i < 32; i++) {
      final chunk = await file.at(at, 24);
      if (chunk.length < 24) return null;
      final data = ByteData.sublistView(chunk);
      if (_is(chunk, 0, 'fmt ')) {
        final format = data.getUint16(8, Endian.little);
        // Plain samples, whole or floating. WAV can also wrap lossy sound.
        if (format != 1 && format != 3) return null;
        return AudioFacts('WAV',
            lossless: true,
            kbps: (data.getUint32(16, Endian.little) * 8 / 1000).round());
      }
      final size = data.getUint32(4, Endian.little);
      at += 8 + size + (size & 1);
    }
    return null;
  }

  static Future<AudioFacts?> _mp4(_Reader file, double seconds) async {
    var at = 0;
    var sound = 0;
    String? format;
    for (var i = 0; i < 4000 && at + 8 <= file.length; i++) {
      final head = await file.at(at, 16);
      if (head.length < 8) break;
      final data = ByteData.sublistView(head);
      var size = data.getUint32(0);
      if (size == 1 && head.length == 16) size = data.getUint64(8);
      if (size == 0) size = file.length - at;
      if (size < 8) break;
      if (_is(head, 4, 'mdat')) sound += size - 8;
      if (_is(head, 4, 'moov')) {
        final moov =
            latin1.decode(await file.at(at, size < 4 << 20 ? size : 4 << 20));
        final tables = 'stsd'.allMatches(moov).toList();
        // More than one track may be a film; its size says nothing here.
        if (tables.length != 1) return null;
        final entry = tables.single.start + 16;
        if (entry + 4 <= moov.length) {
          format = moov.substring(entry, entry + 4);
        }
      }
      at += size;
    }
    final kbps = _rate(sound, seconds);
    return switch (format) {
      'mp4a' => AudioFacts('AAC', kbps: kbps),
      'alac' => AudioFacts('ALAC', lossless: true, kbps: kbps),
      'fLaC' => AudioFacts('FLAC', lossless: true, kbps: kbps),
      'Opus' => AudioFacts('Opus', kbps: kbps),
      'ac-3' => AudioFacts('Dolby Digital', kbps: kbps),
      'ec-3' => AudioFacts('Dolby Digital Plus', kbps: kbps),
      _ => null,
    };
  }

  static bool _is(List<int> bytes, int at, String text) {
    if (bytes.length < at + text.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (bytes[at + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }
}

class _Reader {
  _Reader(this._file, this.length);

  final RandomAccessFile _file;
  final int length;

  Future<Uint8List> at(int offset, int count) async {
    if (offset >= length) return Uint8List(0);
    await _file.setPosition(offset);
    return _file.read(count);
  }
}
