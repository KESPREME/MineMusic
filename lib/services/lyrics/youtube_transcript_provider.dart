// lib/services/lyrics/youtube_transcript_provider.dart
// The captions of the exact video that is playing, as timed lines.
//
// Two anonymous requests:
//
//   player {videoId}  -> the list of caption tracks, each with its own address
//   GET that address  -> the cues, as JSON
//
// WHY NOT `get_transcript`
//
// It is what this source used to call, and it answers 400 "Precondition check
// failed" whichever client asks, so the source never had a single answer.
//
// WHICH TRACK
//
// Only captions a person wrote: speech recognition over music is not a lyric.
// And only in the language that is sung - a translated subtitle track would be
// shown as the words of the song. The recognised track says which language that
// is; without one, captions are taken only when there is no choice to make.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/lyrics_entry.dart';
import 'lyric_notes.dart';
import 'lyrics_http.dart';

class YouTubeTranscriptProvider {
  YouTubeTranscriptProvider({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static const String _playerUrl =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  // The client InnerTubeService calls IOS (its constants are private).
  static const String _clientVersion = '20.51.39';
  static const String _clientId = '5';
  static const String _userAgent =
      'com.google.ios.youtube/20.51.39 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)';

  static final RegExp _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// A whole cue in square brackets describes a sound, such as `[Music]`.
  static final RegExp _soundCue = RegExp(r'^\[[^\]]*\]$');

  Future<List<LyricsEntry>?> getLyrics({required String? videoId}) async {
    if (videoId == null || !_videoId.hasMatch(videoId)) return null;
    try {
      final player = await _player(videoId);
      final address = player == null ? null : trackAddress(player);
      if (address == null) return null;

      final response = await _client.get(
        Uri.parse(address),
        headers: const {'User-Agent': _userAgent},
      ).timeout(LyricsHttp.requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      return linesFromCaptions(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('YouTubeTranscript: lookup failed: $e');
      return null;
    }
  }

  Future<Object?> _player(String videoId) async {
    final response = await _client
        .post(
          Uri.parse(_playerUrl),
          headers: const <String, String>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'X-YouTube-Client-Name': _clientId,
            'X-YouTube-Client-Version': _clientVersion,
            'User-Agent': _userAgent,
          },
          body: jsonEncode(<String, dynamic>{
            'context': <String, dynamic>{
              'client': <String, dynamic>{
                'clientName': 'IOS',
                'clientVersion': _clientVersion,
                'osVersion': '18.2.22C152',
                'hl': 'en',
                'gl': 'US',
              },
            },
            'videoId': videoId,
          }),
        )
        .timeout(LyricsHttp.requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  /// Where the captions to show are, asked for as JSON, or null when no track
  /// will do.
  @visibleForTesting
  static String? trackAddress(Object? player) {
    if (player is! Map) return null;
    final captions = player['captions'];
    if (captions is! Map) return null;
    final list = captions['playerCaptionsTracklistRenderer'];
    if (list is! Map) return null;
    final tracks = list['captionTracks'];
    if (tracks is! List) return null;

    String language(Map track) =>
        '${track['languageCode'] ?? ''}'.split('-').first.toLowerCase();

    final written = <Map>[];
    String? sung;
    for (final track in tracks) {
      if (track is! Map || track['baseUrl'] is! String) continue;
      if (track['kind'] == 'asr') {
        sung ??= language(track);
      } else {
        written.add(track);
      }
    }
    if (written.isEmpty) return null;

    final Map chosen;
    if (sung != null) {
      final matching = written.where((t) => language(t) == sung);
      if (matching.isEmpty) return null;
      chosen = matching.first;
    } else {
      if (written.map(language).toSet().length > 1) return null;
      chosen = written.first;
    }

    // The address may already name a format, and the first one given wins.
    final base = (chosen['baseUrl'] as String)
        .replaceAll(RegExp(r'&fmt=[^&]*'), '');
    return '$base&fmt=json3';
  }

  /// Timed lines from a `json3` caption document.
  @visibleForTesting
  static List<LyricsEntry>? linesFromCaptions(Object? document) {
    if (document is! Map) return null;
    final events = document['events'];
    if (events is! List) return null;

    final cues = <({int start, int? end, String text})>[];
    for (final event in events) {
      if (event is! Map) continue;
      final start = event['tStartMs'];
      final segments = event['segs'];
      if (start is! num || segments is! List) continue;
      final raw = segments
          .map((s) => s is Map && s['utf8'] is String ? s['utf8'] as String : '')
          .join()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (isNoteOnly(raw) || _soundCue.hasMatch(raw)) continue;
      final duration = event['dDurationMs'];
      cues.add((
        start: start.toInt(),
        end: duration is num ? start.toInt() + duration.toInt() : null,
        text: trimNotes(raw),
      ));
    }
    if (cues.isEmpty) return null;
    cues.sort((a, b) => a.start.compareTo(b.start));

    final lines = <LyricsEntry>[];
    for (var i = 0; i < cues.length; i++) {
      final cue = cues[i];
      final next = i + 1 < cues.length ? cues[i + 1].start : null;
      var end = cue.end;
      // Captions overlap the next cue to stay readable. A line is over when the
      // next one starts.
      if (end != null && next != null && end > next) end = next;
      lines.add(LyricsEntry(timeMs: cue.start, endMs: end, text: cue.text));
    }
    return lines;
  }

  void dispose() => _client.close();
}
