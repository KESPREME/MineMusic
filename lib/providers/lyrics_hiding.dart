// When the Lyrics screen's controls get out of the words' way. The settings of
// that screen only, in both looks.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LyricsHiding extends ChangeNotifier {
  /// What the app and its settings share.
  static final LyricsHiding instance = LyricsHiding();

  /// The times offered; 0 is Off.
  static const List<int> choices = [0, 3, 5, 10, 30];

  static const String _scrollKey = 'lyrics_hide_on_scroll';
  static const String _secondsKey = 'lyrics_hide_after_seconds';

  bool _onScroll = true;
  int _seconds = 5;

  bool get onScroll => _onScroll;
  int get seconds => _seconds;

  /// The stillness after which they leave; null for never.
  Duration? get after => _seconds == 0 ? null : Duration(seconds: _seconds);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _onScroll = prefs.getBool(_scrollKey) ?? true;
    final seconds = prefs.getInt(_secondsKey);
    _seconds = choices.contains(seconds) ? seconds! : 5;
    notifyListeners();
  }

  Future<void> setOnScroll(bool value) async {
    if (value == _onScroll) return;
    _onScroll = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_scrollKey, value);
  }

  Future<void> setSeconds(int value) async {
    if (value == _seconds) return;
    _seconds = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(_secondsKey, value);
  }

  @visibleForTesting
  void debugReset() {
    _onScroll = true;
    _seconds = 5;
  }
}
