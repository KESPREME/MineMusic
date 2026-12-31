import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/lyrics_hiding.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('as it was: hides on scroll and after 5 s', () async {
    final hiding = LyricsHiding();
    await hiding.load();
    expect(hiding.onScroll, isTrue);
    expect(hiding.seconds, 5);
    expect(hiding.after, const Duration(seconds: 5));
  });

  test('both settings come back after a restart', () async {
    final hiding = LyricsHiding();
    var told = 0;
    hiding.addListener(() => told++);
    await hiding.setOnScroll(false);
    await hiding.setSeconds(30);
    expect(told, 2);

    final again = LyricsHiding();
    await again.load();
    expect(again.onScroll, isFalse);
    expect(again.after, const Duration(seconds: 30));

    await again.setSeconds(0);
    final off = LyricsHiding();
    await off.load();
    expect(off.after, isNull, reason: '0 is Off');
  });

  test('a time that is not offered reads as the usual one', () async {
    SharedPreferences.setMockInitialValues(
        {'lyrics_hide_after_seconds': 7});
    final hiding = LyricsHiding();
    await hiding.load();
    expect(hiding.seconds, 5);
  });
}
