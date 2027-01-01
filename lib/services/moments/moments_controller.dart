// What Home's moment card shows now: the switch, the dismissals and the clock.
//
// Looked at again when the app comes back, when midnight passes while it is
// open and when the phone's language or country changes. No polling: one timer
// for the next midnight, and only while the app is in front. A new time zone is
// seen when the app is next looked at.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/tokens/motion.dart';
import '../replay/replay_archive.dart' show ReplayArchive, yearToReview;
import 'moment.dart';
import 'moment_dates.dart' show kIndia;
import 'moment_picker.dart';
import 'year_in_review_hook.dart';

/// Debug builds only: `--dart-define=MOMENT=diwali` shows that card whatever
/// the date. A kind's name, with `_eve` for the evening before.
const String kMomentPreview = String.fromEnvironment('MOMENT');

/// The moment [name] asks to preview, or null when it names none.
Moment? previewMoment(String name, DateTime now) {
  final eve = name.toLowerCase().endsWith('_eve');
  final base = name.toLowerCase().replaceAll('_eve', '').replaceAll('_', '');
  for (final kind in MomentKind.values) {
    final known = kind.name.toLowerCase();
    if (known == base || (kind == MomentKind.yearInReview && base == 'year')) {
      return Moment(kind, now.year, eve: eve);
    }
  }
  return null;
}

/// Many phones in India speak US English, so its time zone, which it shares only
/// with Sri Lanka, counts as well as its language.
@visibleForTesting
String? countryFrom(String? locale, Duration offset) =>
    offset == const Duration(hours: 5, minutes: 30) && locale != 'LK'
        ? kIndia
        : locale;

String? _phoneCountry() => countryFrom(
    WidgetsBinding.instance.platformDispatcher.locale.countryCode,
    DateTime.now().timeZoneOffset);

class MomentsController extends ChangeNotifier with WidgetsBindingObserver {
  MomentsController({
    DateTime Function()? clock,
    String? Function()? country,
    this.year = kYearInReview,
    this.preview = kMomentPreview,
  })  : _clock = clock ?? DateTime.now,
        _country = country ?? _phoneCountry;

  /// What the app, its Home and its settings share.
  static MomentsController instance = MomentsController();

  static const String enabledKey = 'moments_enabled';
  static const String dismissedKey = 'moments_dismissed';

  final DateTime Function() _clock;
  final String? Function() _country;
  final YearInReviewHook year;
  final String preview;

  bool _enabled = true;
  bool _loaded = false;
  final Set<String> _dismissed = {};
  int? _readyYear;
  Moment? _current;
  bool _started = false;
  bool _inFront = true;
  bool _owesYear = false;
  Timer? _midnight;
  int _asked = 0;

  bool get enabled => _enabled;

  /// Nothing before [load]: a dismissed card must not show for a moment.
  Moment? get current => _current;

  bool isDismissed(Moment moment) => _dismissed.contains(moment.id);

  /// Reads the switch and the dismissals, and decides, before Home is drawn.
  /// [askYear] false leaves a year not known to be ready for [start] to ask
  /// about, as that may read a year of listening.
  Future<void> load({bool askYear = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(enabledKey) ?? true;
      _dismissed.addAll(prefs.getStringList(dismissedKey) ?? const []);
      final known = prefs.getInt(ReplayArchive.readyKey);
      if (known == yearToReview(_clock())) _readyYear = known;
    } catch (e) {
      // Unread: show nothing rather than a card that was put away.
      if (kDebugMode) debugPrint('Moments: could not read: $e');
      return;
    }
    _loaded = true;
    if (askYear) return refresh();
    _owesYear = true;
    _publish();
  }

  /// Follows the app coming and going, and midnight.
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _armMidnight();
    if (!_owesYear) return;
    _owesYear = false;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(refresh()));
  }

  @override
  void dispose() {
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _midnight?.cancel();
    super.dispose();
  }

  /// Today's answer from what is already known, told to nobody. For a Home
  /// that is just being opened, in its own build.
  Moment? evaluate() => _current = _pick();

  /// Looks again, and asks whether a year is ready.
  Future<void> refresh() async {
    final asked = ++_asked;
    _armMidnight();
    if (!_loaded || !_enabled) {
      _publish();
      return;
    }
    final answer = _askYear();
    try {
      _readyYear = await answer.timeout(Motion.momentPatience);
    } on TimeoutException {
      // Show what is certain; the year follows when it is known.
      _publish();
      final late = await answer;
      if (asked != _asked) return;
      _readyYear = late;
    }
    if (asked == _asked) _publish();
  }

  Future<int?> _askYear() async {
    try {
      return await year.yearReady(_clock());
    } catch (e) {
      if (kDebugMode) debugPrint('Moments: year in review: $e');
      return null;
    }
  }

  Moment? _pick() {
    if (!_loaded || !_enabled) return null;
    final now = _clock();
    if (kDebugMode && preview.isNotEmpty) {
      final asked = previewMoment(preview, now);
      if (asked != null) return isDismissed(asked) ? null : asked;
    }
    return pickMoment(
      now: now,
      country: _country(),
      readyYear: _readyYear,
      dismissed: isDismissed,
    );
  }

  void _publish() {
    final next = _pick();
    if (next == _current) return;
    _current = next;
    notifyListeners();
  }

  /// Gone for this event and year, for good.
  Future<void> dismiss(Moment moment) async {
    if (!_dismissed.add(moment.id)) return;
    _current = _pick();
    notifyListeners();
    // A preview is not a real choice.
    if (kDebugMode && preview.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(dismissedKey, _dismissed.toList()..sort());
    } catch (e) {
      if (kDebugMode) debugPrint('Moments: could not keep a dismissal: $e');
    }
  }

  Future<void> setEnabled(bool value) async {
    if (value == _enabled) return;
    _enabled = value;
    _current = _pick();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledKey, value);
    } catch (e) {
      if (kDebugMode) debugPrint('Moments: could not keep the switch: $e');
    }
    if (value) await refresh();
  }

  void _armMidnight() {
    _midnight?.cancel();
    _midnight = null;
    if (!_started || !_inFront || !_enabled) return;
    final now = _clock();
    final next = DateTime(now.year, now.month, now.day + 1);
    // A second past, so that it is surely the new day.
    _midnight = Timer(
        next.difference(now) + const Duration(seconds: 1), () => refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _inFront = true;
        unawaited(refresh());
      case AppLifecycleState.paused || AppLifecycleState.detached:
        _inFront = false;
        _midnight?.cancel();
        _midnight = null;
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        break;
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) => unawaited(refresh());
}
