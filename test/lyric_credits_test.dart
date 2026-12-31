import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/lyrics/lyric_words.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/services/lyrics/lyric_credits.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_cache_db.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';

List<LyricsEntry> _song() => [
      LyricsEntry(timeMs: 0, text: 'Lyrics by：Someone/Somebody'),
      LyricsEntry(timeMs: 2000, text: 'Composed by：Someone'),
      LyricsEntry(timeMs: 4000, text: 'Harry：'),
      LyricsEntry(timeMs: 5000, text: 'Baby I'),
      LyricsEntry(timeMs: 9000, text: 'I wanna know'),
    ];

Future<LyricsLookupResult> _lookup(FakeLyricsWorld w) => w.service.lookup(
    title: 'T', artist: 'A', durationMs: 200000, prioritizeSyllable: false);

List<String> _sung(LyricsLookupResult r) => [
      for (final e in r.entries)
        if (!e.isMusicalBreak && e.text.trim().isNotEmpty) e.text,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('credits and singer names are not lyrics', () {
    for (final t in [
      'Lyrics by：Jacob Kasher/Charlie Puth',
      'Composed by: Someone',
      'Produced by：Someone',
      'Written by：Someone',
      '作词：某人',
      '作曲 : 某人',
      'Liam：',
      'All：',
    ]) {
      expect(isCreditLine(t), isTrue, reason: t);
    }
  });

  test('sung lines that look alike stay', () {
    for (final t in [
      'Written by the stars above',
      'And then she said:',
      'Music by the river: that was us',
      'Harry',
      'Remember what I told you：never let go',
      '',
      '• • •',
    ]) {
      expect(isCreditLine(t), isFalse, reason: t);
    }
  });

  test('a list without credits is handed back as it is', () {
    final lines = lineSyncedLines('x');
    expect(identical(withoutCredits(lines), lines), isTrue);
  });

  test('an answer is shown without its credits', () async {
    final w = FakeLyricsWorld();
    w[LyricsProvider.betterLyricsPortato].reply(_song());
    expect(_sung(await _lookup(w)), ['Baby I', 'I wanna know']);
  });

  test('an answer of nothing but credits is a miss', () async {
    final w = FakeLyricsWorld();
    w[LyricsProvider.betterLyricsPortato].reply(_song().take(3).toList());
    w[LyricsProvider.kugou].reply(lineSyncedLines('real'));
    expect((await _lookup(w)).provider, LyricsProvider.kugou);
  });

  test('lyrics saved before this lose their credits too', () async {
    final w = FakeLyricsWorld();
    await w.cache.put(
      'k',
      '[00:00.00]Composed by：Someone\n[00:05.00]Baby I\n[00:09.00]I wanna know',
      true,
      LyricsProvider.betterLyricsPortato.name,
    );
    // Any key: this cache answers every lookup with its one row.
    final row = w.cache.rows.remove('k')!;
    final service = LyricsService.forTesting(
      cache: _OneRow(row),
      forgetSecret: (_) async {},
    );
    final r = await service.lookup(title: 'T', artist: 'A');
    expect(r.fromCache, isTrue);
    expect(_sung(r), ['Baby I', 'I wanna know']);
  });

  test('codes left in the words are written out, and timings follow', () {
    final cleaned = cleanLyrics([
      LyricsEntry(timeMs: 0, text: 'untouched'),
      LyricsEntry(
        timeMs: 1000,
        text: 'I&apos;m comin&#39;',
        words: const [
          WordTiming(timeMs: 1000, durationMs: 200, text: 'I&apos;m'),
        ],
        lyricWords: const [
          LyricWord(startMs: 1000, endMs: 1200, text: 'I&apos;m', syllables: [
            LyricSyllable(startMs: 1000, endMs: 1100, start: 0, end: 7),
            LyricSyllable(startMs: 1100, endMs: 1200, start: 7, end: 8),
          ]),
        ],
      ),
    ]);
    expect(cleaned.first.text, 'untouched');
    expect(cleaned.last.text, "I'm comin'");
    expect(cleaned.last.words!.single.text, "I'm");
    final word = cleaned.last.lyricWords!.single;
    expect(word.text, "I'm");
    expect([for (final s in word.syllables) (s.start, s.end)], [(0, 2), (2, 3)]);
  });
}

class _OneRow extends FakeLyricsCache {
  _OneRow(this.row);
  final LyricsCacheEntry row;
  @override
  Future<LyricsCacheEntry?> get(String key) async => row;
}
