// lib/services/lyrics/lyric_credits.dart
// Lines some sources time like lyrics though nobody sings them: who wrote the
// song ("Composed by：...") and who sings the next line ("Harry：").

import '../../models/lyrics_entry.dart';

/// "Lyrics by：", "Produced by:". The colon is required: "Written by the stars"
/// is a line somebody sings.
final RegExp _credit = RegExp(
  r'^\s*(?:lyrics|words|music|composed|written|produced|arranged|mixed|mastered|recorded)'
  r'(?:\s*(?:&|and|/)\s*\w+)?\s+by\s*[:：]',
  caseSensitive: false,
);

/// The same credits as the Chinese catalogues write them.
final RegExp _creditCjk =
    RegExp(r'^\s*(?:作词|作曲|编曲|制作人|作詞|編曲|製作人|词|曲)\s*[:：]');

/// A singer's name and nothing else. Only the full-width colon: a sung line can
/// end in an ordinary one.
final RegExp _singer = RegExp(r'^[^:：]{1,40}：\s*$');

bool isCreditLine(String text) =>
    _credit.hasMatch(text) ||
    _creditCjk.hasMatch(text) ||
    _singer.hasMatch(text);

/// [entries] without credit lines; the same list when there are none.
List<LyricsEntry> withoutCredits(List<LyricsEntry> entries) =>
    entries.any((e) => isCreditLine(e.text))
        ? [
            for (final e in entries)
              if (!isCreditLine(e.text)) e,
          ]
        : entries;
