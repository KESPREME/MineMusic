// KEPT FOR GOOD: compact totals per year, so a year outlives the play log.
//
// The log (ListeningStats) drops its oldest plays beyond 20,000. Every play is
// folded into its year here as it is recorded, exactly once:
//
//   * [_mark] names the last log entry folded (start second, track) and how much
//     of it. Entries after it in the log are new; that one may have grown (pause
//     and resume add to it). Position in the log decides, not the clock, so a
//     device clock set back loses nothing.
//   * It is written after the log. A crash between the two leaves this behind,
//     and the next start folds what is missing. Never the other way round.
//
// Bounded: the newest year keeps its top few hundred songs, artists and albums,
// earlier years fewer. Totals, months, days and the distinct counts are kept
// whole. Local to this phone, like the log.
//
// A stored value this build cannot read is set aside first and never written
// over while the one spare place is taken.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../listening_stats.dart';

/// One song, artist, album or genre of a year.
class ArchiveItem {
  ArchiveItem({
    required this.name,
    this.by = '',
    this.art = '',
    this.ms = 0,
    this.plays = 0,
    this.last = 0,
    this.artMs = 0,
    this.album = '',
    this.genre,
    this.source = 'youtube',
  });

  String name;

  /// The artist of a song or album.
  String by;
  String art;
  int ms;
  int plays;

  /// Start second of the latest play, which decides between equals.
  int last;

  /// Listening behind [art]: the most heard song lends its cover.
  int artMs;

  // Songs only.
  String album;
  String? genre;
  String source;

  ArchiveItem copy() => ArchiveItem(
        name: name,
        by: by,
        art: art,
        ms: ms,
        plays: plays,
        last: last,
        artMs: artMs,
        album: album,
        genre: genre,
        source: source,
      );

  List<Object?> _toJson(bool song) => [
        name,
        by,
        art,
        ms,
        plays,
        last,
        artMs,
        if (song) ...[album, genre, if (source != 'youtube') source],
      ];

  static ArchiveItem? _fromJson(Object? v) {
    if (v is! List || v.length < 7) return null;
    final name = v[0], by = v[1], art = v[2];
    if (name is! String || by is! String || art is! String) return null;
    for (var i = 3; i < 7; i++) {
      if (v[i] is! int) return null;
    }
    return ArchiveItem(
      name: name,
      by: by,
      art: art,
      ms: v[3] as int,
      plays: v[4] as int,
      last: v[5] as int,
      artMs: v[6] as int,
      album: v.length > 7 && v[7] is String ? v[7] as String : '',
      genre: v.length > 8 && v[8] is String ? v[8] as String : null,
      source: v.length > 9 && v[9] is String ? v[9] as String : 'youtube',
    );
  }
}

/// How many items a year keeps. Trimming waits for [slack] more than [keep], so
/// a newcomer has time to climb before it is judged.
@immutable
class ArchiveLimit {
  const ArchiveLimit(this.keep, this.slack);

  final int keep;
  final int slack;

  static const songs = ArchiveLimit(500, 200);
  static const artists = ArchiveLimit(300, 100);
  static const albums = ArchiveLimit(300, 100);
  static const genres = ArchiveLimit(60, 30);

  /// Years that are over.
  static const pastSongs = ArchiveLimit(200, 0);
  static const pastArtists = ArchiveLimit(150, 0);
  static const pastAlbums = ArchiveLimit(150, 0);
}

/// The totals of one calendar year, by local time when each play was folded.
class ArchiveYear {
  ArchiveYear(this.year);

  final int year;

  int ms = 0;
  int plays = 0;

  /// Start second of the earliest play.
  int? first;

  final List<int> monthMs = List.filled(12, 0);
  final List<int> monthPlays = List.filled(12, 0);

  /// Monday first.
  final List<int> weekdayMs = List.filled(7, 0);
  final List<int> hourMs = List.filled(24, 0);

  /// Listening per day of the year, 0 for 1 January.
  final Map<int, int> dayMs = {};

  final Map<String, ArchiveItem> songs = {};
  final Map<String, ArchiveItem> artists = {};
  final Map<String, ArchiveItem> albums = {};
  final Map<String, ArchiveItem> genres = {};

  /// Hashes of everything that had a counted play, kept or not.
  final Set<int> seenSongs = {};
  final Set<int> seenArtists = {};
  final Set<int> seenAlbums = {};

  /// More distinct things than this are not told apart.
  static const int maxSeen = 30000;

  String? _encoded;
  int _changes = 0;

  void _touched() {
    _encoded = null;
    _changes++;
  }

  static int dayOfYear(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day)
          .difference(DateTime.utc(t.year))
          .inDays;

  static int _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  static void _see(Set<int> into, String key) {
    if (into.length < maxSeen) into.add(_hash(key));
  }

  /// Adds the part of [r] beyond [folded] milliseconds. [track] is null for time
  /// played with no song known.
  void add(PlayRecord r, ListenedTrack? track, {int folded = 0}) {
    final added = r.ms - folded;
    if (added <= 0) return;
    _touched();
    final at = r.start;
    final sec = r.startMs ~/ 1000;
    final counted = ListeningStats.countedPlay.inMilliseconds;
    // A play is one once it reaches the threshold, and only once.
    final isPlay = folded < counted && r.ms >= counted;

    ms += added;
    monthMs[at.month - 1] += added;
    weekdayMs[at.weekday - 1] += added;
    hourMs[at.hour] += added;
    final day = dayOfYear(at);
    dayMs[day] = (dayMs[day] ?? 0) + added;
    if (first == null || sec < first!) first = sec;
    if (isPlay) {
      plays++;
      monthPlays[at.month - 1]++;
    }
    if (track == null) return;

    ArchiveItem credit(
        Map<String, ArchiveItem> into, String key, ArchiveItem Function() make) {
      final item = into.putIfAbsent(key, make);
      item.ms += added;
      if (isPlay) item.plays++;
      if (sec > item.last) item.last = sec;
      return item;
    }

    final song = credit(songs, track.id, () => ArchiveItem(name: track.title));
    song
      ..name = track.title
      ..by = track.artist
      ..album = track.album
      ..art = track.artUrl
      ..genre = track.genre ?? song.genre
      ..source = track.source;
    if (isPlay) _see(seenSongs, track.id);

    void cover(ArchiveItem item) {
      if (track.artUrl.isNotEmpty && song.ms >= item.artMs) {
        item
          ..art = track.artUrl
          ..artMs = song.ms;
      }
    }

    final credited = splitArtists(track.artist);
    for (final name in credited) {
      final key = name.toLowerCase();
      cover(credit(artists, key, () => ArchiveItem(name: name)));
      if (isPlay) _see(seenArtists, key);
    }

    final album = track.album.trim();
    // A track whose album is its own title is a single.
    if (album.isNotEmpty &&
        album.toLowerCase() != track.title.trim().toLowerCase()) {
      final lead = credited.firstOrNull ?? track.artist;
      final key = '${album.toLowerCase()}|${lead.toLowerCase()}';
      cover(credit(albums, key, () => ArchiveItem(name: album, by: lead)));
      if (isPlay) _see(seenAlbums, key);
    }

    final genre = track.genre;
    if (genre != null && genre.isNotEmpty) {
      credit(genres, genre.toLowerCase(), () => ArchiveItem(name: genre));
    }
  }

  /// Takes [other] in as well: a year added to another for "All time".
  void merge(ArchiveYear other) {
    _touched();
    ms += other.ms;
    plays += other.plays;
    final f = other.first;
    if (f != null && (first == null || f < first!)) first = f;
    for (var i = 0; i < 12; i++) {
      monthMs[i] += other.monthMs[i];
      monthPlays[i] += other.monthPlays[i];
    }
    for (var i = 0; i < 7; i++) {
      weekdayMs[i] += other.weekdayMs[i];
    }
    for (var i = 0; i < 24; i++) {
      hourMs[i] += other.hourMs[i];
    }
    void items(
        Map<String, ArchiveItem> into, Map<String, ArchiveItem> from) {
      from.forEach((key, item) {
        final have = into[key];
        if (have == null) {
          into[key] = item.copy();
          return;
        }
        have
          ..ms += item.ms
          ..plays += item.plays;
        if (item.last > have.last) have.last = item.last;
        if (item.artMs > have.artMs) {
          have
            ..art = item.art
            ..artMs = item.artMs;
        }
      });
    }

    items(songs, other.songs);
    items(artists, other.artists);
    items(albums, other.albums);
    items(genres, other.genres);
    seenSongs.addAll(other.seenSongs);
    seenArtists.addAll(other.seenArtists);
    seenAlbums.addAll(other.seenAlbums);
  }

  /// A copy to add the song still playing to, for the screen.
  ArchiveYear copy() {
    final out = ArchiveYear(year)..merge(this);
    out.dayMs.addAll(dayMs);
    return out;
  }

  static void _trim(Map<String, ArchiveItem> items, ArchiveLimit limit) {
    if (items.length <= limit.keep + limit.slack) return;
    final order = items.entries.toList()
      ..sort((a, b) {
        var c = b.value.plays.compareTo(a.value.plays);
        if (c == 0) c = b.value.ms.compareTo(a.value.ms);
        if (c == 0) c = b.value.last.compareTo(a.value.last);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    for (final e in order.skip(limit.keep)) {
      items.remove(e.key);
    }
  }

  void trim({required bool over}) {
    final before = songs.length + artists.length + albums.length + genres.length;
    _trim(songs, over ? ArchiveLimit.pastSongs : ArchiveLimit.songs);
    _trim(artists, over ? ArchiveLimit.pastArtists : ArchiveLimit.artists);
    _trim(albums, over ? ArchiveLimit.pastAlbums : ArchiveLimit.albums);
    _trim(genres, ArchiveLimit.genres);
    if (songs.length + artists.length + albums.length + genres.length !=
        before) {
      _touched();
    }
  }

  static String _packSet(Set<int> set) =>
      base64Encode(Uint32List.fromList(set.toList()).buffer.asUint8List());

  static Iterable<int> _unpackSet(Object? v) {
    final bytes = Uint8List.fromList(base64Decode(v as String));
    return bytes.buffer.asUint32List(0, bytes.length ~/ 4);
  }

  /// Enough to be felt when it is written out between two frames.
  bool get isLarge => _encoded == null && songs.length > 200;

  /// [encode], done ahead on another isolate. Of no use, and no harm, when the
  /// year changes meanwhile.
  Future<void> encodeAside() async {
    final at = _changes;
    final text = await compute(_encodeYear, this);
    if (at == _changes) _encoded = text;
  }

  static String _encodeYear(ArchiveYear y) => y.encode();

  /// Kept until the year changes, so a finished year is written out once.
  String encode() => _encoded ??= jsonEncode({
        'ms': ms,
        'p': plays,
        if (first != null) 'f': first,
        'mm': monthMs,
        'mp': monthPlays,
        'wd': weekdayMs,
        'hr': hourMs,
        'd': {for (final e in dayMs.entries) '${e.key}': e.value},
        'songs': {for (final e in songs.entries) e.key: e.value._toJson(true)},
        'artists': {
          for (final e in artists.entries) e.key: e.value._toJson(false)
        },
        'albums': {
          for (final e in albums.entries) e.key: e.value._toJson(false)
        },
        'genres': {
          for (final e in genres.entries) e.key: e.value._toJson(false)
        },
        'ss': _packSet(seenSongs),
        'sa': _packSet(seenArtists),
        'sl': _packSet(seenAlbums),
      });

  /// Throws on a year that cannot be read; a bad item costs only itself.
  static ArchiveYear decode(int year, Object? value) {
    final j = value as Map<String, dynamic>;
    final out = ArchiveYear(year)
      ..ms = j['ms'] as int
      ..plays = j['p'] as int
      ..first = j['f'] as int?;
    void fill(List<int> into, String key) {
      final list = j[key] as List<dynamic>;
      for (var i = 0; i < into.length; i++) {
        into[i] = list[i] as int;
      }
    }

    fill(out.monthMs, 'mm');
    fill(out.monthPlays, 'mp');
    fill(out.weekdayMs, 'wd');
    fill(out.hourMs, 'hr');
    (j['d'] as Map<String, dynamic>).forEach((day, ms) {
      final at = int.tryParse(day);
      if (at != null && ms is int) out.dayMs[at] = ms;
    });
    void items(Map<String, ArchiveItem> into, String key) =>
        (j[key] as Map<String, dynamic>).forEach((id, v) {
          final item = ArchiveItem._fromJson(v);
          if (item != null) into[id] = item;
        });
    items(out.songs, 'songs');
    items(out.artists, 'artists');
    items(out.albums, 'albums');
    items(out.genres, 'genres');
    out.seenSongs.addAll(_unpackSet(j['ss']));
    out.seenArtists.addAll(_unpackSet(j['sa']));
    out.seenAlbums.addAll(_unpackSet(j['sl']));
    return out;
  }
}

/// Splits an artist credit into the artists it names.
List<String> splitArtists(String credit) => credit
    .split(_artistJoin)
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

final RegExp _artistJoin = RegExp(
    r'\s*(?:,|&|\bfeat\.?|\bft\.?|\bfeaturing\b|\s+x\s+)\s*',
    caseSensitive: false);

/// The year there is to look back on at [now], enough or not: this one through
/// December, last year through January.
int? yearToReview(DateTime now) => switch (now.month) {
      DateTime.december => now.year,
      DateTime.january => now.year - 1,
      _ => null,
    };

class ReplayArchive {
  static const String storageKey = 'replay_archive_v1';
  static const String asideKey = '${storageKey}_unreadable';

  /// The last year found ready to be looked back on, so that the totals need
  /// not be read to know it again.
  static const String readyKey = 'replay_year_ready';

  final Map<int, ArchiveYear> _years = {};

  /// The last log entry folded: start second, milliseconds of it, track.
  (int, int, String?)? _mark;

  /// Start second of the first play ever folded (since the last clear).
  int? _since;

  bool _dirty = false;

  /// False while the stored value is one this build cannot read and there is no
  /// place to keep it.
  bool _mayWrite = true;
  bool _recovered = false;
  bool _forgotten = false;

  Map<int, ArchiveYear> get years => Map.unmodifiable(_years);

  DateTime? get since {
    final s = _since;
    return s == null ? null : DateTime.fromMillisecondsSinceEpoch(s * 1000);
  }

  /// Years that were stored but could not be read.
  final Set<int> _lost = {};

  /// Folds whatever of [records] is not in yet. True when anything was.
  bool fold(List<PlayRecord> records, Map<String, ListenedTrack> tracks) {
    if (records.isEmpty) return false;
    // Totals that do not say how far they go: beside what the log says, never
    // on top of it.
    final blind = _mark == null && _years.isNotEmpty;
    final changed = !blind && _add(records, tracks);
    if (!blind && _lost.isEmpty) return changed;
    final fresh = ReplayArchive().._add(records, tracks);
    fresh._years.forEach((year, theirs) {
      final ours = _years[year];
      if (ours == null || theirs.ms > ours.ms) _years[year] = theirs;
    });
    if (blind) _mark = fresh._mark;
    final s = fresh._since;
    if (s != null && (_since == null || s < _since!)) _since = s;
    _lost.clear();
    return _dirty = true;
  }

  bool _add(List<PlayRecord> records, Map<String, ListenedTrack> tracks) {
    final mark = _mark;
    var from = 0;
    var folded = false;

    void add(PlayRecord r, [int before = 0]) {
      if (r.ms <= before) return;
      final year = r.start.year;
      (_years[year] ??= ArchiveYear(year))
          .add(r, r.trackId == null ? null : tracks[r.trackId], folded: before);
      final sec = r.startMs ~/ 1000;
      if (_since == null || sec < _since!) _since = sec;
      folded = true;
    }

    var at = -1;
    if (mark != null) {
      for (var i = records.length - 1; i >= 0; i--) {
        if (records[i].startMs ~/ 1000 == mark.$1 &&
            records[i].trackId == mark.$3) {
          at = i;
          break;
        }
      }
      if (at >= 0) {
        add(records[at], mark.$2);
        from = at + 1;
      }
    }
    for (var i = from; i < records.length; i++) {
      // The marked entry is gone from the log: only what is newer than it.
      if (mark != null && at < 0 && records[i].startMs ~/ 1000 <= mark.$1) {
        continue;
      }
      add(records[i]);
    }
    if (!folded) return false;

    final last = records.last;
    final sec = last.startMs ~/ 1000;
    var ms = last.ms;
    if (mark != null &&
        mark.$1 == sec &&
        mark.$3 == last.trackId &&
        mark.$2 > ms) {
      ms = mark.$2;
    }
    _mark = (sec, ms, last.trackId);

    final newest = _years.keys.reduce((a, b) => a > b ? a : b);
    for (final y in _years.values) {
      y.trim(over: y.year != newest);
    }
    _dirty = true;
    return true;
  }

  /// Reads what is stored, into an empty archive.
  Future<void> load(SharedPreferences prefs) async {
    final raw = prefs.getString(storageKey);
    final read = raw == null ? null : _parse(raw);
    final aside = prefs.getString(asideKey);
    if (read != null) {
      _years.addAll(read.years);
      _mark = read.mark;
      _since = read.since;
      _lost.addAll(read.lost);
    }
    if (raw != null && (read == null || !read.whole) && raw != aside) {
      // A copy first, or nothing is saved over the only one.
      if (aside != null || !await prefs.setString(asideKey, raw)) {
        _mayWrite = false;
      }
    }
    if (aside == null || aside == raw) return;
    final other = _parse(aside);
    if (other == null || !other.whole) return;
    // The same listening seen twice: the fuller year, never the sum.
    other.years.forEach((year, theirs) {
      final ours = _years[year];
      if (ours == null || theirs.ms > ours.ms) _years[year] = theirs;
    });
    _lost.removeAll(other.years.keys);
    final s = other.since;
    if (s != null && (_since == null || s < _since!)) _since = s;
    _mark ??= other.mark;
    _recovered = true;
    _dirty = true;
  }

  static ({
    Map<int, ArchiveYear> years,
    (int, int, String?)? mark,
    int? since,
    Set<int> lost,
    bool whole,
  })? _parse(String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['v'] != 1) return null;
      var whole = true;
      final lost = <int>{};
      final years = <int, ArchiveYear>{};
      (j['years'] as Map<String, dynamic>).forEach((name, value) {
        try {
          final year = int.parse(name);
          years[year] = ArchiveYear.decode(year, value);
        } catch (_) {
          whole = false;
          if (int.tryParse(name) case final year?) lost.add(year);
        }
      });
      final m = j['mark'];
      return (
        years: years,
        mark: m is List && m.length == 3 && m[0] is int && m[1] is int
            ? (m[0] as int, m[1] as int, m[2] as String?)
            : null,
        since: j['since'] as int?,
        lost: lost,
        whole: whole,
      );
    } catch (_) {
      return null;
    }
  }

  String _encode() {
    final m = _mark;
    final years = _years.entries
        .map((e) => '"${e.key}":${e.value.encode()}')
        .join(',');
    return '{"v":1,"since":${jsonEncode(_since)},'
        '"mark":${jsonEncode(m == null ? null : [m.$1, m.$2, m.$3])},'
        '"years":{$years}}';
  }

  /// One write, so what is stored is always a whole archive.
  Future<void> save() async {
    if (!_dirty || !_mayWrite) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _dirty = false;
      for (final y in _years.values) {
        if (!y.isLarge) continue;
        await y.encodeAside();
        if (_forgotten) return;
      }
      if (!await prefs.setString(storageKey, _encode())) {
        _dirty = true;
        return;
      }
      if (_recovered) {
        _recovered = false;
        await prefs.remove(asideKey);
      }
    } catch (e) {
      _dirty = true;
      debugPrint('ReplayArchive: save failed: $e');
    }
  }

  /// What is on disk, for a caller with no live log (the Home card).
  static Future<Map<int, ArchiveYear>> storedYears() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      return raw == null ? const {} : _parse(raw)?.years ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// Forgets everything; the stored copies go too.
  void forget() {
    _forgotten = true;
    _lost.clear();
    _years.clear();
    _mark = null;
    _since = null;
    _dirty = false;
    _recovered = false;
    _mayWrite = true;
  }

  static Future<void> removeStored(SharedPreferences prefs) async {
    await prefs.remove(storageKey);
    await prefs.remove(asideKey);
    await prefs.remove(readyKey);
  }
}
