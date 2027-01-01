// lib/services/listening_stats.dart
//
// WHAT YOU LISTENED TO, AND FOR HOW LONG - measured, never estimated.
//
// One local log feeds every listening surface (the Library's Replay cards, the
// Replay screen, the story). It records PLAYS: one entry each time a track
// becomes current, carrying the wall-clock time audio was actually playing
// while it was. A session opens when the player reports playing and closes when
// it reports anything else or the track changes. Nothing is inferred from
// durations (a skipped song is seconds, not three minutes) and nothing ticks:
// no timer runs, so this costs nothing while music plays and cannot keep a
// widget test from settling.
//
// A play COUNTS as a play once it reaches [countedPlay] (30 s, the common
// industry threshold); shorter ones still add their minutes.
//
// Private by construction: the log lives in this device's preferences and is
// never sent anywhere.
//
// A stored log is never written over unread. One this build cannot read (damaged,
// or written by a newer version) is first set aside under [asideKey], and is
// taken back in as soon as it can be read. There is one such copy: with the
// slot taken by another log, the stored one is left where it is and nothing is
// saved. A bad entry costs that entry, and is written back as it was.
//
// The log is bounded; each play is also folded into per-year totals that are
// kept for good (replay/replay_archive.dart).
//
// Known gap, stated rather than hidden: a session still open when the process is
// killed is lost, because it is only written when it closes.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'backup/restore_signal.dart';
import 'replay/replay_archive.dart';

/// What the log remembers about a track: enough to draw it, nothing more.
@immutable
class ListenedTrack {
  const ListenedTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.artUrl,
    this.genre,
    this.source = 'youtube',
  });

  factory ListenedTrack.of(Track t) => ListenedTrack(
        id: t.id,
        title: t.trackName,
        artist: t.artistName,
        album: t.albumName,
        artUrl: t.albumArtUrl,
        genre: (t.genre?.trim().isEmpty ?? true) ? null : t.genre!.trim(),
        source: t.source,
      );

  final String id;
  final String title;
  final String artist;
  final String album;
  final String artUrl;
  final String? genre;
  final String source;

  Track toTrack() => Track(
        id: id,
        trackName: title,
        artistName: artist,
        albumName: album,
        albumArtUrl: artUrl,
        previewUrl: '',
        genre: genre,
        source: source,
      );

  Map<String, dynamic> toJson() => {
        't': title,
        'a': artist,
        'l': album,
        'u': artUrl,
        if (genre != null) 'g': genre,
        if (source != 'youtube') 's': source,
      };

  static ListenedTrack fromJson(String id, Map<String, dynamic> j) =>
      ListenedTrack(
        id: id,
        title: j['t'] as String? ?? '',
        artist: j['a'] as String? ?? '',
        album: j['l'] as String? ?? '',
        artUrl: j['u'] as String? ?? '',
        genre: j['g'] as String?,
        source: j['s'] as String? ?? 'youtube',
      );
}

/// One play: when it started, how long audio played, and what (null = time the
/// player reported playing with no track known, which still counts as minutes).
@immutable
class PlayRecord {
  const PlayRecord({required this.startMs, required this.ms, this.trackId});

  final int startMs;
  final int ms;
  final String? trackId;

  DateTime get start => DateTime.fromMillisecondsSinceEpoch(startMs);

  PlayRecord withMs(int value) =>
      PlayRecord(startMs: startMs, ms: value, trackId: trackId);
}

class ListeningStats extends ChangeNotifier {
  ListeningStats({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// The original minutes-only total (`{"y": year, "ms": total}`). Read once and
  /// kept as untracked minutes for its year; never written again.
  static const String storageKey = 'listening_stats_v1';

  /// The play log.
  static const String logKey = 'listening_log_v1';

  /// A log this build could not read.
  static const String asideKey = '${logKey}_unreadable';

  /// A single session longer than this is a clock jump (time zone change, a
  /// device clock corrected by the network), not listening. It is capped.
  static const Duration maxSession = Duration(hours: 12);

  /// How long a play must last to count as a play.
  static const Duration countedPlay = Duration(seconds: 30);

  /// Oldest plays are dropped beyond this, which bounds the stored size
  /// (~40 bytes a play) at well under a megabyte - years of listening.
  static const int maxRecords = 20000;

  final DateTime Function() _clock;

  final List<PlayRecord> _records = [];
  final Map<String, ListenedTrack> _tracks = {};

  /// Minutes known only as a total, per year (the pre-log counter).
  final Map<int, int> _untrackedMs = {};

  /// Per-year totals, which outlive the log.
  ReplayArchive get archive => _archive;
  ReplayArchive _archive = ReplayArchive();

  ListenedTrack? _current;
  DateTime? _openedAt;

  /// Index in [_records] of the play the current track is adding to, or null
  /// when the current track has not played yet.
  int? _openRecord;

  bool _loaded = false;
  bool _loading = false;
  bool get isLoaded => _loaded;

  /// Every play, oldest first. Read-only.
  List<PlayRecord> get records => List.unmodifiable(_records);

  /// Metadata for every track in [records].
  Map<String, ListenedTrack> get tracks => Map.unmodifiable(_tracks);

  /// Moves on whenever the log changes.
  int get revision => _revision;
  int _revision = 0;
  Map<String, int>? _lastPlayed;
  Map<String, int>? _counts;

  void _logChanged() {
    _revision++;
    _lastPlayed = null;
    _counts = null;
  }

  /// When each track was last played (epoch ms), from the log. A track played
  /// before the log existed is simply absent. Read once per change of the log.
  Map<String, int> lastPlayedAt() =>
      _lastPlayed ??= Map.unmodifiable(_readLastPlayed());

  Map<String, int> _readLastPlayed() {
    final out = <String, int>{};
    for (final r in _records) {
      final id = r.trackId;
      if (id == null) continue;
      final at = r.startMs;
      if (at > (out[id] ?? 0)) out[id] = at;
    }
    return out;
  }

  /// Counted plays (>= [countedPlay]) per track id, over the whole log.
  Map<String, int> playCounts() =>
      _counts ??= Map.unmodifiable(_readPlayCounts());

  Map<String, int> _readPlayCounts() {
    final counted = countedPlay.inMilliseconds;
    final out = <String, int>{};
    for (final r in _records) {
      final id = r.trackId;
      if (id == null || r.ms < counted) continue;
      out[id] = (out[id] ?? 0) + 1;
    }
    return out;
  }

  /// Minutes known only as a yearly total.
  Map<int, int> get untrackedMs => Map.unmodifiable(_untrackedMs);

  /// The open session's elapsed time, for totals shown while music plays.
  int get openSessionMs {
    final open = _openedAt;
    return open == null ? 0 : _sessionMs(open, _clock());
  }

  /// When the open session started, if one is open.
  DateTime? get openedAt => _openedAt;

  /// The track the open session belongs to.
  ListenedTrack? get currentTrack => _current;

  /// Milliseconds played this calendar year, the open session included.
  int get msThisYear {
    final now = _clock();
    var ms = _untrackedMs[now.year] ?? 0;
    if (_loaded) {
      ms += _archive.years[now.year]?.ms ?? 0;
    } else {
      for (final r in _records) {
        if (r.start.year == now.year) ms += r.ms;
      }
    }
    final open = _openedAt;
    if (open != null) ms += _sessionMs(open, now);
    return ms;
  }

  int get minutesThisYear => msThisYear ~/ Duration.millisecondsPerMinute;

  /// Calendar years with a minute or more of listening, newest first.
  List<int> get years {
    final ms = <int, int>{..._untrackedMs};
    void add(int year, int value) => ms[year] = (ms[year] ?? 0) + value;
    if (_loaded) {
      for (final y in _archive.years.values) {
        add(y.year, y.ms);
      }
    } else {
      for (final r in _records) {
        add(r.start.year, r.ms);
      }
    }
    final open = _openedAt;
    if (open != null) add(_clock().year, openSessionMs);
    return [
      for (final e in ms.entries)
        if (e.value >= Duration.millisecondsPerMinute) e.key,
    ]..sort((a, b) => b.compareTo(a));
  }

  // ── Feeding ────────────────────────────────────────────────────────────

  /// Feed from the player's playing / not-playing transitions.
  void onPlayingChanged(bool playing) {
    final now = _clock();
    if (playing) {
      _openedAt ??= now;
      return;
    }
    if (_closeSession(now)) _changed();
  }

  /// Feed whenever the current track changes. The time played so far belongs
  /// to the outgoing track; a new play starts for the incoming one.
  void onTrackChanged(Track? track) {
    final next = track == null ? null : ListenedTrack.of(track);
    if (next?.id == _current?.id) {
      // Same track, possibly with better metadata (enrichment). Keep the newer.
      if (next != null) {
        _current = next;
        if (_tracks.containsKey(next.id)) _tracks[next.id] = next;
      }
      return;
    }
    final now = _clock();
    final wasPlaying = _openedAt != null;
    final wrote = _closeSession(now);
    _current = next;
    _openRecord = null;
    if (wasPlaying) _openedAt = now;
    if (wrote) _changed();
  }

  /// Closes the open session into the current play. True when anything was
  /// recorded.
  bool _closeSession(DateTime now) {
    final open = _openedAt;
    if (open == null) return false;
    _openedAt = null;
    var from = open;
    var wrote = false;

    // A session that began last year: its last-year part is last year's play,
    // and this year's part starts a new one at midnight.
    final yearStart = DateTime(now.year);
    if (from.isBefore(yearStart)) {
      wrote |= _add(from, yearStart);
      _openRecord = null;
      from = yearStart;
    }
    wrote |= _add(from, now);
    return wrote;
  }

  bool _add(DateTime from, DateTime to) {
    var ms = to.difference(from).inMilliseconds;
    if (ms <= 0) return false;
    if (ms > maxSession.inMilliseconds) ms = maxSession.inMilliseconds;

    final track = _current;
    if (track != null) _tracks[track.id] = track;
    final at = _openRecord;
    // A play paused over New Year is not added to last year's.
    if (at != null &&
        at < _records.length &&
        _records[at].start.year == from.year) {
      _records[at] = _records[at].withMs(_records[at].ms + ms);
    } else {
      _records.add(PlayRecord(
        startMs: from.millisecondsSinceEpoch,
        ms: ms,
        trackId: track?.id,
      ));
      _openRecord = _records.length - 1;
    }
    _logChanged();
    return true;
  }

  void _changed() {
    // Before the trim: nothing leaves the log unfolded.
    _fold();
    _trim();
    notifyListeners();
    _store();
  }

  /// Adds what the log holds to the year totals. Only a log that has been read:
  /// what was folded before is known only then.
  void _fold() {
    if (_loaded) _archive.fold(_records, _tracks);
  }

  /// The log first, then the totals: a crash between leaves them behind, and
  /// the next start catches up.
  ///
  /// One at a time: what changes while it is written goes in the next, once.
  Future<void> _store() {
    if (_storing) {
      _storeAgain = true;
      return _stored;
    }
    _storing = true;
    return _stored = _storeNow();
  }

  /// The last write, done or not.
  Future<void> _stored = Future.value();

  /// What was counted so far is on disk, or could not be written.
  Future<void> settled() => _stored;

  Future<void> _storeNow() async {
    try {
      do {
        _storeAgain = false;
        if (await _persist()) await _archive.save();
      } while (_storeAgain);
    } finally {
      _storing = false;
    }
  }

  bool _storing = false;
  bool _storeAgain = false;

  void _trim() {
    final excess = _records.length - maxRecords;
    if (excess <= 0) return;
    _records.removeRange(0, excess);
    _logChanged();
    final open = _openRecord;
    _openRecord = open == null || open < excess ? null : open - excess;
    final live = {for (final r in _records) r.trackId};
    _tracks.removeWhere((id, _) => !live.contains(id) && id != _current?.id);
  }

  int _sessionMs(DateTime open, DateTime now) {
    final yearStart = DateTime(now.year);
    final from = open.isBefore(yearStart) ? yearStart : open;
    final ms = now.difference(from).inMilliseconds;
    if (ms <= 0) return 0;
    return ms > maxSession.inMilliseconds ? maxSession.inMilliseconds : ms;
  }

  // ── Storage ────────────────────────────────────────────────────────────

  /// Restores the log. Safe to call while a session is open or after plays were
  /// recorded: what was counted before it finished is kept, not overwritten.
  Future<void> load() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final clears = _clears;

      final raw = prefs.getString(logKey);
      var log = raw == null ? null : _StoredLog.parse(raw);
      final aside = prefs.getString(asideKey);
      if (raw != null && log == null && raw != aside) {
        // No copy, no "read": nothing may be saved over the only one.
        if (aside != null || !await prefs.setString(asideKey, raw)) return;
      }
      final recovered =
          aside == null || aside == raw ? null : _StoredLog.parse(aside);
      if (recovered != null) log = recovered..add(log);

      final legacy = prefs.getString(storageKey);
      final legacyTotal = legacy == null ? null : _legacyTotal(legacy);
      final archive = ReplayArchive();
      await archive.load(prefs);
      // Cleared while this was being read: what was read is gone.
      if (clears != _clears) return;

      _archive = archive;
      if (log != null) _restore(log);
      if (legacyTotal != null) {
        final (year, ms) = legacyTotal;
        _untrackedMs[year] = (_untrackedMs[year] ?? 0) + ms;
      }
      _loaded = true;
      // On the first run this is the whole log; later, what a crash left out.
      _fold();

      final owed = _dirtyBeforeLoad || legacyTotal != null || recovered != null;
      _dirtyBeforeLoad = false;
      // The old places go only once what they held is in the log on disk.
      if (!owed) {
        await _archive.save();
      } else if (await _persist()) {
        if (legacyTotal != null) await prefs.remove(storageKey);
        if (recovered != null) await prefs.remove(asideKey);
        await _archive.save();
      }
      notifyListeners();
    } catch (e) {
      debugPrint('ListeningStats: load failed: $e');
    } finally {
      _loading = false;
    }
  }

  /// The old minutes-only total, as (year, ms). Null when it cannot be read; it
  /// then stays where it is.
  static (int, int)? _legacyTotal(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic> &&
          json['y'] is int &&
          json['ms'] is int &&
          (json['ms'] as int) >= 0) {
        return (json['y'] as int, json['ms'] as int);
      }
    } catch (_) {}
    return null;
  }

  void _restore(_StoredLog log) {
    log.tracks.forEach((id, t) => _tracks.putIfAbsent(id, () => t));
    log.untracked.forEach((year, ms) {
      _untrackedMs[year] = (_untrackedMs[year] ?? 0) + ms;
    });
    // Restored plays are older than anything recorded this session.
    _records.insertAll(0, log.plays);
    _logChanged();
    final open = _openRecord;
    if (open != null) _openRecord = open + log.plays.length;
    _badPlays = log.badPlays;
    _badTracks = log.badTracks;
    _badUntracked = log.badUntracked;
  }

  /// Stored entries this build cannot read, written back as they were.
  List<Object?> _badPlays = const [];
  Map<String, Object?> _badTracks = const {};
  Map<String, Object?> _badUntracked = const {};

  /// Moved on by [clear], so that a read in progress knows to drop what it read.
  int _clears = 0;

  /// Something changed before the stored log was read: write once after it is.
  bool _dirtyBeforeLoad = false;

  /// True when the log is on disk as it stands.
  Future<bool> _persist() async {
    // Never write before the stored log has been read: the write would replace
    // years of plays with this session's, and the read would then count this
    // session twice.
    if (!_loaded) {
      _dirtyBeforeLoad = true;
      return false;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final clears = _clears;
      final used = {for (final r in _records) r.trackId}..remove(null);
      final log = {
          'v': 1,
          'tracks': {
            ..._badTracks,
            for (final id in used)
              if (_tracks[id] != null) id: _tracks[id]!.toJson(),
          },
          'untracked': {
            ..._badUntracked,
            for (final e in _untrackedMs.entries) '${e.key}': e.value,
          },
          'plays': [
            ..._badPlays,
            for (final r in _records)
              [
                r.startMs ~/ 1000,
                r.ms,
                if (r.trackId != null) r.trackId,
              ],
          ],
        };
      // A long log takes longer to write out than a frame lasts.
      final text = _records.length > 1000
          ? await compute(jsonEncode, log)
          : jsonEncode(log);
      // Cleared meanwhile: there is nothing to keep.
      if (clears != _clears) return false;
      return await prefs.setString(logKey, text);
    } catch (e) {
      debugPrint('ListeningStats: save failed: $e');
      return false;
    }
  }

  /// A restore is about to replace the stored log: nothing is written over it,
  /// and what was read is let go. [reloadAfterRestore] reads it again; plays
  /// counted in between are added to it.
  void holdForRestore() {
    _loaded = false;
    _records.clear();
    _logChanged();
    _tracks.clear();
    _untrackedMs.clear();
    _badPlays = const [];
    _badTracks = const {};
    _badUntracked = const {};
    _openRecord = null;
    // A save already on its way must not land on the restored totals.
    _archive.forget();
    _clears++;
  }

  Future<void> reloadAfterRestore() async {
    if (restoreUnfinished) return;
    await load();
    notifyListeners();
  }

  /// Forget everything (Replay > Clear listening history).
  Future<void> clear() async {
    _records.clear();
    _logChanged();
    _tracks.clear();
    _untrackedMs.clear();
    _badPlays = const [];
    _badTracks = const {};
    _badUntracked = const {};
    _openRecord = null;
    _archive.forget();
    _archive = ReplayArchive();
    _clears++;
    // Nothing stored is wanted any more, so the log may be written again.
    _loaded = true;
    _dirtyBeforeLoad = false;
    if (_openedAt != null) _openedAt = _clock();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(logKey);
      await prefs.remove(storageKey);
      await prefs.remove(asideKey);
      await ReplayArchive.removeStored(prefs);
    } catch (_) {}
  }
}

/// A stored log, read entry by entry.
class _StoredLog {
  final List<PlayRecord> plays = [];
  final Map<String, ListenedTrack> tracks = {};
  final Map<int, int> untracked = {};
  final List<Object?> badPlays = [];
  final Map<String, Object?> badTracks = {};
  final Map<String, Object?> badUntracked = {};

  /// The furthest a [DateTime] reaches, in seconds.
  static const int _maxSeconds = 8640000000000;

  /// Null when [raw] is not a log this build reads.
  static _StoredLog? parse(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['v'] != 1) return null;
      final log = _StoredLog();
      (json['tracks'] as Map<String, dynamic>?)?.forEach((id, value) {
        try {
          log.tracks[id] =
              ListenedTrack.fromJson(id, value as Map<String, dynamic>);
        } catch (_) {
          log.badTracks[id] = value;
        }
      });
      (json['untracked'] as Map<String, dynamic>?)?.forEach((y, ms) {
        final year = int.tryParse(y);
        if (year != null && ms is int && ms >= 0) {
          log.untracked[year] = ms;
        } else {
          log.badUntracked[y] = ms;
        }
      });
      for (final p in json['plays'] as List<dynamic>? ?? const []) {
        if (p is List &&
            p.length >= 2 &&
            p[0] is int &&
            (p[0] as int).abs() <= _maxSeconds &&
            p[1] is int &&
            (p.length == 2 || p[2] is String?)) {
          log.plays.add(PlayRecord(
            startMs: (p[0] as int) * 1000,
            ms: p[1] as int,
            trackId: p.length > 2 ? p[2] as String? : null,
          ));
        } else {
          log.badPlays.add(p);
        }
      }
      return log;
    } catch (_) {
      return null;
    }
  }

  /// Takes [newer] in as well. A play in both is counted once.
  void add(_StoredLog? newer) {
    if (newer == null) return;
    final seen = {for (final p in plays) (p.startMs, p.trackId)};
    plays.addAll(
        newer.plays.where((p) => !seen.contains((p.startMs, p.trackId))));
    plays.sort((a, b) => a.startMs.compareTo(b.startMs));
    tracks.addAll(newer.tracks);
    // The larger, not the sum: a total carried into both is the same minutes.
    newer.untracked.forEach((year, ms) {
      if (ms > (untracked[year] ?? 0)) untracked[year] = ms;
    });
    badPlays.addAll(newer.badPlays);
    badTracks.addAll(newer.badTracks);
    badUntracked.addAll(newer.badUntracked);
  }
}
