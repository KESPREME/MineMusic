// lib/services/lyrics/lyric_notes.dart
// The note signs YouTube puts in its own lyrics and captions.
//
// A line that is nothing but note signs marks an instrumental break: it is not
// sung text, so it is left out and the silence it covers is shown as a gap (see
// LyricsService.withInstrumentalGaps). Signs around a sung line are decoration,
// and left on they would make the line read as a break too
// (LyricsEntry.isMusicalBreak).

const String _notes = '♩♪♫♬🎵🎶🎼';

final RegExp _onlyNotes = RegExp('^[\\s$_notes]+\$', unicode: true);

final RegExp _edgeNotes =
    RegExp('^[\\s$_notes]+|[\\s$_notes]+\$', unicode: true);

/// Whether [text] has nothing in it to sing.
bool isNoteOnly(String text) => text.isEmpty || _onlyNotes.hasMatch(text);

/// [text] without the note signs around it.
String trimNotes(String text) => text.replaceAll(_edgeNotes, '');
