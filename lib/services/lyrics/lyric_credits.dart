// lib/services/lyrics/lyric_credits.dart
// Lines some sources time like lyrics though nobody sings them: who wrote the
// song ("Composed by：...") and who sings the next line ("Harry：").

import '../../models/lyrics_entry.dart';
import 'lyric_words.dart';
import 'provider_lyrics.dart' show decodeLyricEntities;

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

/// What every source's lines, and those saved earlier, go through before they
/// are shown.
List<LyricsEntry> cleanLyrics(List<LyricsEntry> entries) =>
    withoutCredits(withoutEntities(entries));

final RegExp _entity = RegExp(r'&(?:#\d+|#x[0-9a-fA-F]+|[a-z]+);');

/// [entries] with "I&apos;m" written "I'm"; the same list when there is none.
List<LyricsEntry> withoutEntities(List<LyricsEntry> entries) =>
    entries.any((e) => _entity.hasMatch(e.text))
        ? [
            for (final e in entries)
              if (_entity.hasMatch(e.text))
                LyricsEntry(
                  timeMs: e.timeMs,
                  endMs: e.endMs,
                  text: decodeLyricEntities(e.text),
                  words: [
                    for (final w in e.words ?? const <WordTiming>[])
                      WordTiming(
                        timeMs: w.timeMs,
                        durationMs: w.durationMs,
                        text: decodeLyricEntities(w.text),
                      ),
                  ].orNull,
                  lyricWords: [
                    for (final w in e.lyricWords ?? const <LyricWord>[])
                      _decoded(w),
                  ].orNull,
                )
              else
                e,
          ]
        : entries;

extension<T> on List<T> {
  List<T>? get orNull => isEmpty ? null : this;
}

/// The syllables point into the word's text, which gets shorter.
LyricWord _decoded(LyricWord word) {
  if (!_entity.hasMatch(word.text)) return word;
  final text = decodeLyricEntities(word.text);
  int at(int offset) => decodeLyricEntities(word.text.substring(0, offset))
      .length
      .clamp(0, text.length);
  return LyricWord(
    startMs: word.startMs,
    endMs: word.endMs,
    text: text,
    syllables: [
      for (final s in word.syllables)
        LyricSyllable(
          startMs: s.startMs,
          endMs: s.endMs,
          start: at(s.start),
          end: at(s.end),
        ),
    ],
  );
}

/// [entries] without credit lines; the same list when there are none.
List<LyricsEntry> withoutCredits(List<LyricsEntry> entries) =>
    entries.any((e) => isCreditLine(e.text))
        ? [
            for (final e in entries)
              if (!isCreditLine(e.text)) e,
          ]
        : entries;
