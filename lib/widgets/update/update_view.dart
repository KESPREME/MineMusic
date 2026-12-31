// lib/widgets/update/update_view.dart
//
// WHAT BOTH THEMES' UPDATE SCREENS READ FROM THE UPDATER, without a look of its
// own (Material You imports it too, so nothing here may draw glass or name a
// colour):
//
//   * [UpdateSelector] and [updatePhase]: a page rebuilds when what it SHOWS
//     changes, not on each of the ~10 progress ticks a second.
//   * [GlidingProgress]: those ticks as one movement, for painters.
//   * the look of the hero, the Download / Verify / Install rail, the version
//     line, the screen reader's sentence.
//   * the release notes: folding a long list, and reading a plain body.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../design/tokens/motion.dart';
import '../../services/app_platform.dart';
import '../../services/update/release_notes.dart' show plainFromMarkdown;
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../utils/update_format.dart';
import 'update_copy.dart';

/// Rebuilds [builder] only when [select] gives a different value.
class UpdateSelector<T> extends StatefulWidget {
  const UpdateSelector({
    super.key,
    required this.listenable,
    required this.select,
    required this.builder,
    this.child,
  });

  final Listenable listenable;
  final T Function() select;
  final Widget Function(BuildContext context, T value, Widget? child) builder;

  /// Passed through to [builder], never rebuilt by a change of the value.
  final Widget? child;

  @override
  State<UpdateSelector<T>> createState() => _UpdateSelectorState<T>();
}

class _UpdateSelectorState<T> extends State<UpdateSelector<T>> {
  late T _value;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(UpdateSelector<T> old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (widget.select() != _value) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _value = widget.select();
    return widget.builder(context, _value, widget.child);
  }
}

/// Everything a whole update page lays out from. Progress, bytes, speed and
/// time left are deliberately not in it.
typedef UpdatePhase = ({
  UpdateStatus status,
  ReleaseInfo? release,
  String? error,
  UpdateStatus? failedDuring,
  UpdateProblem? problem,
  bool reconnecting,
  DateTime? checkedAt,
  AppInfo installed,
  UpdateChannel channel,
  bool autoCheck,
});

UpdatePhase updatePhase(UpdateService s) {
  final state = s.state;
  return (
    status: state.status,
    release: state.release,
    error: state.error,
    failedDuring: state.failedDuring,
    problem: state.problem,
    reconnecting: state.reconnecting,
    checkedAt: state.checkedAt,
    installed: s.installed,
    channel: s.channel,
    autoCheck: s.autoCheck,
  );
}

/// Where the progress is heading in [s]: what a ring or a fill should reach.
double updateProgressOf(UpdateState s) => switch (s.status) {
      UpdateStatus.downloading => s.progress.clamp(0.0, 1.0),
      UpdateStatus.verifying ||
      UpdateStatus.ready ||
      UpdateStatus.installing ||
      UpdateStatus.needsPermission =>
        1,
      UpdateStatus.failed => s.progress.clamp(0.0, 1.0),
      _ => 0,
    };

/// The progress as one movement: it moves towards each new figure instead of
/// stepping to it, and notifies painters only. It goes forwards only; a fall
/// (a cancel, a new attempt) is taken at once.
class GlidingProgress extends ChangeNotifier implements ValueListenable<double> {
  GlidingProgress({
    required TickerProvider vsync,
    required this.source,
    required this.read,
  }) {
    _controller = AnimationController(vsync: vsync, duration: Motion.normal)
      ..addListener(_step);
    _from = _to = _value = read();
    source.addListener(_take);
  }

  final Listenable source;
  final double Function() read;

  /// The phone asks for no animations: every figure is taken at once.
  bool reduced = false;

  late final AnimationController _controller;
  late double _from, _to, _value;

  @override
  double get value => _value;

  void _take() {
    final to = read();
    if (to == _to) return;
    _from = _value;
    _to = to;
    if (reduced || to < _value) {
      _controller.stop();
      _value = to;
      notifyListeners();
    } else {
      _controller.forward(from: 0);
    }
  }

  void _step() {
    _value = _from + (_to - _from) * _controller.value;
    notifyListeners();
  }

  @override
  void dispose() {
    source.removeListener(_take);
    _controller.dispose();
    super.dispose();
  }
}

/// What the picture at the top stands for.
enum UpdateLook {
  idle,
  checking,
  upToDate,

  /// A newer version this phone cannot take.
  blocked,
  available,
  downloading,
  reconnecting,
  verifying,
  ready,
  installing,
  permission,
  failed,
  offline;

  /// Something is happening that will end by itself.
  bool get busy =>
      this == checking ||
      this == downloading ||
      this == verifying ||
      this == installing;
}

UpdateLook updateLook(UpdateState s) => switch (s.status) {
      UpdateStatus.idle ||
      UpdateStatus.upToDate =>
        s.error?.startsWith('Needs Android') ?? false
            ? UpdateLook.blocked
            : s.status == UpdateStatus.idle
                ? UpdateLook.idle
                : UpdateLook.upToDate,
      UpdateStatus.checking => UpdateLook.checking,
      UpdateStatus.available => UpdateLook.available,
      UpdateStatus.downloading =>
        s.reconnecting ? UpdateLook.reconnecting : UpdateLook.downloading,
      UpdateStatus.verifying => UpdateLook.verifying,
      UpdateStatus.ready => UpdateLook.ready,
      UpdateStatus.installing => UpdateLook.installing,
      UpdateStatus.needsPermission => UpdateLook.permission,
      UpdateStatus.failed => s.problem == UpdateProblem.offline
          ? UpdateLook.offline
          : UpdateLook.failed,
    };

/// The one thing a screen reader is told as the update moves: the state, and
/// while downloading the progress in quarters rather than at every tick.
String updateAnnouncement(UpdateState s, UpdateCopy c) {
  if (s.status == UpdateStatus.downloading) {
    if (s.reconnecting) return '${c.title}. ${c.detail}';
    final quarter = (s.progress * 4).floor().clamp(0, 4) * 25;
    return '${c.title}, $quarter%';
  }
  return '${c.title}. ${c.subtitle}';
}

/// The update's one live region, round the picture at the top: a screen reader
/// hears each new state, and the progress in quarters.
class UpdateAnnouncer extends StatelessWidget {
  const UpdateAnnouncer({
    super.key,
    required this.service,
    required this.now,
    required this.child,
  });

  final UpdateService service;
  final DateTime Function() now;
  final Widget child;

  @override
  Widget build(BuildContext context) => UpdateSelector<String>(
        listenable: service,
        select: () => updateAnnouncement(service.state,
            describeUpdate(service.state, service.installed, now())),
        builder: (context, label, child) => Semantics(
          container: true,
          liveRegion: true,
          label: label,
          child: child,
        ),
        child: child,
      );
}

enum RailState { pending, current, done, failed }

/// Download, Verify, Install. Null until an update is on its way.
List<({String label, RailState state})>? updateRail(UpdateState s) {
  if (s.release == null) return null;
  final (int at, bool broke) = switch (s.status) {
    UpdateStatus.available => (-1, false),
    UpdateStatus.downloading => (0, false),
    UpdateStatus.verifying => (1, false),
    UpdateStatus.ready ||
    UpdateStatus.installing ||
    UpdateStatus.needsPermission =>
      (2, false),
    UpdateStatus.failed => switch (s.failedDuring) {
        UpdateStatus.downloading => (0, true),
        UpdateStatus.verifying => (1, true),
        UpdateStatus.installing => (2, true),
        _ => (-2, false),
      },
    _ => (-2, false),
  };
  if (at == -2) return null;
  return [
    for (final (i, label) in const ['Download', 'Verify', 'Install'].indexed)
      (
        label: label,
        state: i < at
            ? RailState.done
            : i == at
                ? (broke ? RailState.failed : RailState.current)
                : RailState.pending,
      ),
  ];
}

/// The installed version and the offered one, told apart by their builds when
/// the name is the same. Null when there is nothing to compare.
({String from, String to})? updateVersions(ReleaseInfo? r, AppInfo installed) {
  if (r == null || !installed.isKnown) return null;
  final same = r.version == installed.versionName;
  return (
    from: same
        ? versionLabel(installed.versionName, installed.versionCode)
        : installed.versionName,
    to: releaseLabel(r.version, r.build, installed: installed.versionName),
  );
}

/// "Last checked 5 minutes ago", in the words the up to date screen uses.
String? lastCheckedLine(DateTime? checkedAt, AppInfo installed, DateTime now) =>
    checkedAt == null
        ? null
        : describeUpdate(
            UpdateState(status: UpdateStatus.upToDate, checkedAt: checkedAt),
            installed,
            now,
          ).detail;

/// The quiet line that stands where the rail would, on a screen with no update:
/// when it last looked. Null on the others.
String? updateStandingLine(UpdateState s, AppInfo installed, DateTime now) =>
    switch (updateLook(s)) {
      UpdateLook.idle ||
      UpdateLook.upToDate =>
        describeUpdate(s, installed, now).detail,
      UpdateLook.blocked ||
      UpdateLook.checking ||
      UpdateLook.offline ||
      UpdateLook.failed =>
        lastCheckedLine(s.checkedAt, installed, now),
      _ => null,
    };

/// The three lines under the picture.
typedef UpdateWords = ({String title, String subtitle, String? detail});

/// The Software Update screen's words. What it says elsewhere is left out of
/// the third line: when it last looked stands below, and a release's summary
/// heads its notes.
UpdateWords updatePageWords(
    UpdateState s, AppInfo installed, DateTime now) {
  final copy = describeUpdate(s, installed, now);
  var detail = copy.detail;
  if (detail == updateStandingLine(s, installed, now)) detail = null;
  final summary = s.release?.notes.summary;
  if (summary != null && detail == plainFromMarkdown(summary)) detail = null;
  return (title: copy.title, subtitle: copy.subtitle, detail: detail);
}

/// The prompt sheet's: before anything is pressed it says that there is an
/// update, and which.
UpdateWords updatePromptWords(
    UpdateState s, AppInfo installed, DateTime now) {
  final r = s.release;
  if (s.status != UpdateStatus.available || r == null) {
    final copy = describeUpdate(s, installed, now);
    return (title: copy.title, subtitle: copy.subtitle, detail: copy.detail);
  }
  final size = formatBytes(r.asset?.size ?? 0);
  return (
    title: 'Update available',
    subtitle: [
      'Mine Music ${r.version}',
      if (size.isNotEmpty) size,
    ].join(' \u00b7 '),
    detail: s.error,
  );
}

/// Up to three things the sheet says are new.
List<String> updateHighlights(ReleaseNotes notes) => notes.highlights.isNotEmpty
    ? notes.highlights
    : [for (final s in notes.sections) ...s.items].take(3).toList();

/// The sheet's main button: it says "Update now" where the screen names the
/// size, which the sheet has already said.
UpdateCopy updatePromptCopy(UpdateState s, UpdateCopy c) =>
    s.status != UpdateStatus.available
        ? c
        : UpdateCopy(
            title: c.title,
            subtitle: c.subtitle,
            action: c.action,
            actionLabel: 'Update now',
            tone: c.tone,
          );

/// The quiet buttons at a sheet's foot ("Later", "Close"): one set fades into
/// the next, in room that never changes.
class SheetFootSwap extends StatelessWidget {
  const SheetFootSwap({super.key, required this.name, required this.child});

  /// The same name, the same buttons: nothing fades.
  final Object name;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.resolve(context, Motion.emphasized),
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.exit,
        child: SizedBox(
            key: ValueKey(name), width: double.infinity, child: child),
      );
}

/// The end of a sheet's scrolling part melts into the sheet's own [color]
/// instead of being cut where the buttons begin.
class SheetFootFade extends StatelessWidget {
  const SheetFootFade({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: 32,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color.withValues(alpha: 0), color],
              ),
            ),
          ),
        ),
      );
}

// ── release notes ──────────────────────────────────────────────────────────

/// Changes shown before "Show all".
const int kNotesPreviewItems = 8;

/// A section cut in two: what is always shown, and what "Show all" unfolds.
typedef FoldedSection = ({
  ReleaseSection section,
  List<String> shown,
  List<String> folded,
});

/// The first [budget] changes stay; the rest fold away. A list only a little
/// over the budget is not worth a button and stays whole.
({List<FoldedSection> sections, int hidden}) foldNotes(
  List<ReleaseSection> all, {
  int budget = kNotesPreviewItems,
  int slack = 4,
}) {
  final total = all.fold<int>(0, (n, s) => n + s.items.length);
  var room = total <= budget + slack ? total : budget;
  var hidden = 0;
  final out = <FoldedSection>[];
  for (final s in all) {
    final take = room < s.items.length ? room : s.items.length;
    room -= take;
    hidden += s.items.length - take;
    out.add((
      section: s,
      shown: s.items.sublist(0, take),
      folded: s.items.sublist(take),
    ));
  }
  return (sections: out, hidden: hidden);
}

/// What is revealed by [t], from the top down. Nothing is built while it is
/// shut, and the text is laid out once: only the clip's height follows [t].
class RevealBelow extends StatelessWidget {
  const RevealBelow({super.key, required this.t, required this.child});

  final ValueListenable<double> t;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: t,
        child: child,
        builder: (context, value, child) => value <= 0
            ? const SizedBox(width: double.infinity)
            : ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: value,
                  child: child,
                ),
              ),
      );
}

/// A line of a release's plain body.
enum NoteKind { heading, bullet, paragraph }

final RegExp _quoteMark = RegExp(r'^>\s*');
final RegExp _rule = RegExp(r'^(```|~~~|(?:[-*_]\s*){3,}$)');
final RegExp _tableRule = RegExp(r'^\|?[\s:|-]+\|[\s:|-]*$');
final RegExp _headingLine = RegExp(r'^#{1,6}\s+(.+?)(?:\s+#+)?$');
final RegExp _bulletLine =
    RegExp(r'^(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?(.+)$');

/// A body with no sections, line by line and free of block markup. The line
/// that only repeats [summary] is left out.
List<({NoteKind kind, String text})> noteBlocks(String markdown,
    {String? summary}) {
  final out = <({NoteKind kind, String text})>[];
  for (final raw in markdown.replaceAll('\r\n', '\n').split('\n')) {
    var line = raw.trim().replaceFirst(_quoteMark, '');
    // Rules, fences and a table's ruling are layout markers, not words.
    if (line.isEmpty || _rule.hasMatch(line) || _tableRule.hasMatch(line)) {
      continue;
    }
    if (line.startsWith('|')) {
      line = line.split('|').map((c) => c.trim()).where((c) => c.isNotEmpty).join(' · ');
    }
    final h = _headingLine.firstMatch(line);
    if (h != null) {
      out.add((kind: NoteKind.heading, text: h[1]!));
      continue;
    }
    final b = _bulletLine.firstMatch(line);
    if (b != null) {
      out.add((kind: NoteKind.bullet, text: b[1]!));
    } else if (summary == null || plainFromMarkdown(line) != summary) {
      out.add((kind: NoteKind.paragraph, text: line));
    }
  }
  return out;
}

final RegExp _stars = RegExp(r'\*+');
final RegExp _digit = RegExp(r'\d');

/// [s] without the asterisks markup left behind. One with a space on both
/// sides, or a digit, is a sum ("5 * 3") and stays.
String stripStrayStars(String s) => s.replaceAllMapped(_stars, (m) {
      if (m.end - m.start > 1) return '';
      if (m.start == 0 || m.end == s.length) return '';
      final before = s[m.start - 1], after = s[m.end];
      final sum = (before == ' ' && after == ' ') ||
          (_digit.hasMatch(before) && _digit.hasMatch(after));
      return sum ? m[0]! : '';
    });

/// A title or caption with no markup in it.
String plainNote(String s) => stripStrayStars(plainFromMarkdown(s));
