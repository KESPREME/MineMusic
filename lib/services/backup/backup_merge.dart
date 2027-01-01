// What the stored values become on a restore. Pure, apart from writing the
// file's covers into the app's cover folder.

import 'dart:convert';
import 'dart:io';

import '../listening_stats.dart' show ListeningStats;
import 'backup_file.dart';
import 'backup_keys.dart';

enum RestoreMode {
  /// Union with what is here; nothing is removed.
  add,

  /// What the file holds, in place of what is here.
  replace,
}

/// History keeps this many songs (MusicProvider).
const int kHistoryLimit = 20;

class RestoreRequest {
  const RestoreRequest({
    required this.present,
    required this.backup,
    required this.mode,
    required this.coversPath,
    this.settings = false,
  });

  /// The allow list's values as stored now.
  final Map<String, Object> present;
  final BackupData backup;
  final RestoreMode mode;

  /// With [RestoreMode.add]: take the file's settings too.
  final bool settings;

  /// The app's own folder of playlist covers.
  final String coversPath;
}

/// The changes to make: key to new value, null to remove. Only allow-list keys.
Map<String, Object?> planRestore(RestoreRequest request) {
  final present = request.present;
  final incoming = Map<String, Object>.of(request.backup.values);
  final playlists = incoming['userPlaylists'];
  if (playlists is String) {
    incoming['userPlaylists'] = _unpackCovers(
        playlists, request.backup.covers, request.coversPath);
  }

  final plan = <String, Object?>{};
  if (request.mode == RestoreMode.replace) {
    for (final key in {...present.keys, ...incoming.keys}) {
      // Totals of the old log may not stay beside a new one.
      final stale = key == _totalsKey &&
          incoming.containsKey(ListeningStats.logKey);
      if (request.backup.unreadable.contains(key) && !stale) continue;
      plan[key] = incoming[key];
    }
    return plan;
  }

  for (final e in incoming.entries) {
    final spec = backupKeyFor(e.key)!;
    // Decided with the log, below.
    if (spec.merge == BackupMerge.yearTotals) continue;
    final here = present[e.key];
    final Object? next;
    if (spec.category == BackupCategory.settings) {
      next = request.settings ? e.value : here;
    } else if (spec.merge == BackupMerge.legacyMinutes) {
      // The old total was folded into the log when a log was made.
      next = here ??
          (present.containsKey(ListeningStats.logKey) ? null : e.value);
    } else {
      next = here == null ? e.value : _merge(spec.merge, here, e.value);
    }
    if (next != null && next != here) plan[e.key] = next;
  }
  _planYearTotals(plan, present, incoming);
  return plan;
}

final String _totalsKey = replayArchiveBackupKeys.single.name;

Object _merge(BackupMerge rule, Object here, Object theirs) {
  if (rule == BackupMerge.keepHere || here is! String || theirs is! String) {
    return here;
  }
  final Object? mine;
  final Object? other;
  try {
    mine = jsonDecode(here);
    other = jsonDecode(theirs);
  } catch (_) {
    // What this phone cannot read is left as it is.
    return here;
  }
  final merged = switch (rule) {
    BackupMerge.songs => mine is List && other is List
        ? _union(mine, other)
        : null,
    BackupMerge.history => mine is List && other is List
        ? _union(mine, other).take(kHistoryLimit).toList()
        : null,
    BackupMerge.playlists => mine is List && other is List
        ? _playlists(mine, other)
        : null,
    BackupMerge.latestTimes => mine is Map && other is Map
        ? _larger(mine, other)
        : null,
    BackupMerge.listeningLog => mine is Map && other is Map
        ? _log(mine, other)
        : null,
    BackupMerge.keepHere ||
    BackupMerge.legacyMinutes ||
    BackupMerge.yearTotals =>
      null,
  };
  if (merged == null) return here;
  final encoded = jsonEncode(merged);
  // Nothing new: the stored text stays as it was written.
  return encoded == jsonEncode(mine) ? here : encoded;
}

/// An entry's identity: its id, or the whole of it when it has none.
String _id(Object? entry) => entry is Map && entry['id'] is String
    ? 'id:${entry['id']}'
    : 'raw:${jsonEncode(entry)}';

/// This phone's entries in their order, then the file's new ones in theirs.
List<Object?> _union(List<Object?> mine, List<Object?> theirs) {
  final seen = <String>{};
  return [
    for (final entry in [...mine, ...theirs])
      if (seen.add(_id(entry))) entry,
  ];
}

List<Object?> _playlists(List<Object?> mine, List<Object?> theirs) {
  final result = <Object?>[];
  final at = <String, int>{};
  for (final entry in mine) {
    final id = _id(entry);
    if (at.containsKey(id)) continue;
    at[id] = result.length;
    result.add(entry);
  }
  final had = result.isNotEmpty;
  for (final entry in theirs) {
    final id = _id(entry);
    final i = at[id];
    if (i == null) {
      at[id] = result.length;
      // A place in the file's own order would clash with this phone's.
      result.add(had && entry is Map ? ({...entry}..remove('order')) : entry);
    } else {
      result[i] = _playlist(result[i], entry);
    }
  }
  return result;
}

/// The same playlist twice: this phone's, with the songs only the file has
/// added at the end.
Object? _playlist(Object? mine, Object? theirs) {
  if (mine is! Map || theirs is! Map) return mine;
  final songs = mine['tracks'];
  final more = theirs['tracks'];
  if (songs is! List || more is! List) return mine;
  final all = _union(songs, more);
  final result = Map<Object?, Object?>.of(mine);
  if (all.length != songs.length) {
    result['tracks'] = all;
    final a = mine['updatedAt'];
    final b = theirs['updatedAt'];
    if (b is int && (a is! int || b > a)) result['updatedAt'] = b;
  }
  for (final field in ['imageUrl', 'description']) {
    final a = mine[field];
    final b = theirs[field];
    if ((a == null || a == '') && b is String && b.isNotEmpty) {
      result[field] = b;
    }
  }
  if (theirs['pinned'] == true) result['pinned'] = true;
  return result;
}

Map<Object?, Object?> _larger(Map mine, Map theirs) {
  final result = Map<Object?, Object?>.of(mine);
  for (final e in theirs.entries) {
    final a = result[e.key];
    final b = e.value;
    if (a == null || (a is num && b is num && b > a)) result[e.key] = b;
  }
  return result;
}

/// The play log ({v, tracks, untracked, plays}). A play is the same one when it
/// started in the same second with the same song; the longer count of it stands.
Map<Object?, Object?>? _log(Map mine, Map theirs) {
  if (mine['v'] != 1 || theirs['v'] != 1) return null;
  final a = mine['plays'];
  final b = theirs['plays'];
  if (a is! List || b is! List) return null;

  final plays = <String, List<Object?>>{};
  final bad = <String, Object?>{};
  for (final entry in [...a, ...b]) {
    if (entry is List &&
        entry.length >= 2 &&
        entry[0] is int &&
        entry[1] is int) {
      final key = '${entry[0]}|${entry.length > 2 ? entry[2] : ''}';
      final have = plays[key];
      if (have == null || (entry[1] as int) > (have[1] as int)) {
        plays[key] = entry;
      }
    } else {
      bad[jsonEncode(entry)] = entry;
    }
  }
  // Oldest first, as the log is written.
  var ordered = plays.values.toList()
    ..sort((x, y) => (x[0] as int).compareTo(y[0] as int));
  if (ordered.length > ListeningStats.maxRecords) {
    ordered = ordered.sublist(ordered.length - ListeningStats.maxRecords);
  }
  Map section(Map log, String name) =>
      log[name] is Map ? log[name] as Map : const {};
  return {
    'v': 1,
    'tracks': {...section(theirs, 'tracks'), ...section(mine, 'tracks')},
    'untracked':
        _larger(section(mine, 'untracked'), section(theirs, 'untracked')),
    'plays': [...bad.values, ...ordered],
  };
}

// ── Per-year totals ───────────────────────────────────────────────────────
//
// services/replay/replay_archive.dart keeps {v, since, mark, years} beside the
// log. Each play is folded into its year once: the app adds whatever the log
// holds past `mark`. So two sets of totals are never added together.

/// While the logs still hold every play that was counted, the totals are dropped
/// and the app counts the joined log afresh: nothing twice and nothing lost.
/// Once old plays have been trimmed, one side's totals stand with its own mark.
void _planYearTotals(Map<String, Object?> plan, Map<String, Object> present,
    Map<String, Object> incoming) {
  final here = present[_totalsKey];
  final there = incoming[_totalsKey];
  if (here == null && there == null) return;
  final mine = _totals(here);
  final theirs = _totals(there);
  // What cannot be read is left as it is.
  if ((here != null && mine == null) || (there != null && theirs == null)) {
    return;
  }

  const log = ListeningStats.logKey;
  final joined = _firstPlay(plan[log] ?? present[log]);
  bool reaches(Map? totals, Object? ownLog) {
    final since = totals?['since'];
    if (since is! int) return true;
    final own = _firstPlay(ownLog);
    return own != null && own <= since && joined != null && joined <= since;
  }

  if (reaches(mine, present[log]) && reaches(theirs, incoming[log])) {
    if (here != null && plan.containsKey(log)) plan[_totalsKey] = null;
    return;
  }
  if (mine == null) {
    plan[_totalsKey] = there;
  } else if (theirs != null) {
    final encoded = jsonEncode(_joinTotals(mine, theirs));
    if (encoded != jsonEncode(mine)) plan[_totalsKey] = encoded;
  }
}

Map? _totals(Object? stored) {
  if (stored is! String) return null;
  try {
    final map = jsonDecode(stored);
    return map is Map && map['v'] == 1 && map['years'] is Map ? map : null;
  } catch (_) {
    return null;
  }
}

/// The start second of the oldest play of a stored log.
int? _firstPlay(Object? stored) {
  if (stored is! String) return null;
  try {
    final plays = (jsonDecode(stored) as Map)['plays'] as List;
    int? first;
    for (final p in plays) {
      if (p is List && p.isNotEmpty && p[0] is int) {
        final start = p[0] as int;
        if (first == null || start < first) first = start;
      }
    }
    return first;
  } catch (_) {
    return null;
  }
}

/// The side with more listening, with its mark. The other's years are taken only
/// from before the mark's year, which nothing will be added to.
Map<Object?, Object?> _joinTotals(Map mine, Map theirs) {
  int ms(Object? year) =>
      year is Map && year['ms'] is int ? year['ms'] as int : 0;
  int total(Map totals) =>
      (totals['years'] as Map).values.fold(0, (sum, y) => sum + ms(y));
  final swap = total(theirs) > total(mine);
  final base = swap ? theirs : mine;
  final other = swap ? mine : theirs;
  final years = Map<Object?, Object?>.of(base['years'] as Map);
  final mark = base['mark'];
  if (mark is List && mark.isNotEmpty && mark[0] is int) {
    final markYear =
        DateTime.fromMillisecondsSinceEpoch((mark[0] as int) * 1000).year;
    for (final e in (other['years'] as Map).entries) {
      final year = int.tryParse('${e.key}');
      if (year == null || year >= markYear) continue;
      if (!years.containsKey(e.key) || ms(e.value) > ms(years[e.key])) {
        years[e.key] = e.value;
      }
    }
  }
  final since = [mine['since'], theirs['since']].whereType<int>();
  return {
    'v': 1,
    'since': since.isEmpty ? null : since.reduce((x, y) => x < y ? x : y),
    'mark': mark,
    'years': years,
  };
}

final RegExp _link = RegExp('https?://', caseSensitive: false);

/// Writes the file's covers into [folder] and points the playlists at them.
String _unpackCovers(
    String stored, Map<String, String> covers, String folder) {
  final list = jsonDecode(stored) as List<Object?>;
  final sep = Platform.pathSeparator;
  var changed = false;
  for (final playlist in list) {
    if (playlist is! Map) continue;
    final image = playlist['imageUrl'];
    if (image is! String) continue;
    if (image.startsWith(kCoverInFile)) {
      final name = image.substring(kCoverInFile.length);
      final data = covers[name];
      var path = '';
      // The name was checked when the file was read.
      if (data != null && coverName.hasMatch(name)) {
        final target = File('$folder${sep}cover_$name');
        if (!target.existsSync()) {
          target.parent.createSync(recursive: true);
          target.writeAsBytesSync(base64Decode(data), flush: true);
        }
        path = target.path;
      }
      playlist['imageUrl'] = path;
      changed = true;
    } else if (image.startsWith(kCoverOnPhone)) {
      final name = image.substring(kCoverOnPhone.length);
      final file = File('$folder$sep$name');
      playlist['imageUrl'] =
          coverBaseName.hasMatch(name) && file.existsSync() ? file.path : '';
      changed = true;
    } else if (!image.startsWith(_link) && image.isNotEmpty) {
      // Never a path out of a file: this app would read it, and put it in the
      // next backup.
      playlist['imageUrl'] = '';
      changed = true;
    }
  }
  return changed ? jsonEncode(list) : stored;
}
