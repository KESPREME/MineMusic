import '../../models/track.dart';

/// Finding an album when all that is known is its name and an artist's: a song
/// in a search result carries no album id.

String _plain(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r"['’`]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// "Justice, Tame Impala" is by "Tame Impala", and the other way round.
bool _sameArtist(String a, String b) {
  final x = ' ${_plain(a)} ', y = ' ${_plain(b)} ';
  return x.trim().isNotEmpty && y.trim().isNotEmpty && (x.contains(y) || y.contains(x));
}

/// The browse id of the album called [name] by [artist] in [results] (an album
/// search), or null: an album that is merely similar is the wrong album.
String? albumIdNamed(List<Track> results, String name, String artist) {
  final wanted = _plain(name);
  if (wanted.isEmpty) return null;
  for (final r in results) {
    if (!r.id.startsWith('MPREb') && !r.id.startsWith('OLAK')) continue;
    if (_plain(r.trackName) != wanted) continue;
    if (_plain(artist).isEmpty || _sameArtist(r.artistName, artist)) return r.id;
  }
  return null;
}

/// The songs of a song search that say they are from the album [name]; those by
/// [artist] only, if there are any. A search answers with anything that sounds
/// like the words.
List<Track> songsFromAlbum(List<Track> songs, String name, String artist) {
  final wanted = _plain(name);
  final of = [for (final s in songs) if (wanted.isNotEmpty && _plain(s.albumName) == wanted) s];
  final by = [for (final s in of) if (_sameArtist(s.artistName, artist)) s];
  return by.isEmpty ? of : by;
}
