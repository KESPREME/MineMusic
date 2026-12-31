// A hand-driven updater for the update UI tests: set a state, it notifies.

import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/services/update/update_service.dart';

class FakeUpdates extends UpdateService {
  FakeUpdates([this._s = const UpdateState()]);

  UpdateState _s;
  ReleaseInfo? news;
  int skips = 0;

  void set(UpdateState s) {
    _s = s;
    notifyListeners();
  }

  @override
  UpdateState get state => _s;
  @override
  UpdateStatus get status => _s.status;
  @override
  ReleaseInfo? get release => _s.release;
  @override
  double get progress => _s.progress;
  @override
  bool get hasUpdate =>
      _s.release != null &&
      _s.status != UpdateStatus.idle &&
      _s.status != UpdateStatus.upToDate;
  @override
  AppInfo get installed => const AppInfo(
      versionName: '1.0.4', versionCode: 100, packageName: 'x', sdkInt: 34);
  @override
  ReleaseInfo? get whatsNew => news;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> check({bool force = false}) async {}
  @override
  Future<void> refreshAfterResume() async {}
  @override
  Future<void> skipThisVersion() async => skips++;
  @override
  Future<void> markPrompted() async {}
}

/// Eight sections, thirty-five changes of very different lengths, and the
/// markup a hand-written release leaves behind.
const ReleaseNotes longNotes = ReleaseNotes(
  title: 'A **much** bigger update',
  summary: 'Most of the app has been *looked at* again.',
  sections: [
    ReleaseSection(title: 'New', icon: 'sparkle', items: [
      'Equalizer with **presets**',
      'Sleep timer',
      'A queue you can drag into any order, and save as a playlist afterwards',
      'Lyrics',
      'Widgets for the home screen',
    ]),
    ReleaseSection(title: 'Improved', icon: 'improve', items: [
      'Faster search',
      'Downloads resume where they stopped instead of starting over again when '
          'the connection comes and goes on a train',
      'Smoother scrolling',
      'Better covers',
      'Less battery use',
    ]),
    ReleaseSection(title: 'Fixed', icon: 'fix', items: [
      'Pure black no longer tears',
      'A crash on opening *Library* with no songs',
      'Seek bar jumping',
      'Bluetooth controls',
      'The notification sometimes showing the last song',
    ]),
    ReleaseSection(title: 'Look and feel', items: [
      'New icons',
      'Softer motion',
      'Larger touch targets',
      'Clearer text',
    ]),
    ReleaseSection(title: 'Playback', items: [
      'Gapless albums',
      'Crossfade',
      'Volume that remembers',
      'Speed control',
    ]),
    ReleaseSection(title: 'Library', items: [
      'Sort by date added',
      'Hide short files',
      'Folder view',
      'Better duplicates',
    ]),
    ReleaseSection(title: 'Privacy', items: [
      'Nothing leaves the phone without asking',
      'No analytics',
      'Fewer permissions',
      'Local history only',
    ]),
    ReleaseSection(title: 'Under the hood', items: [
      'Newer Flutter',
      'Smaller download',
      'Quicker start',
      'The very last change in the list',
    ]),
  ],
);

ReleaseInfo offered({ReleaseNotes? notes}) => ReleaseInfo(
      version: '1.1.0',
      build: 142,
      tag: 'v1.1.0+142',
      publishedAt: DateTime.utc(2026, 10, 20),
      notes: notes ??
          const ReleaseNotes(
            title: 'Glass that behaves',
            summary: 'A calmer bottom bar and a real equalizer.',
            highlights: ['Equalizer', 'Software update', 'Frosted glass'],
            sections: [
              ReleaseSection(
                  title: 'New', icon: 'sparkle', items: ['Equalizer presets']),
            ],
          ),
      releaseUrl: 'https://github.com/o/r/releases/tag/v1.1.0%2B142',
      asset: ReleaseAsset(
        name: 'MineMusic.apk',
        url: 'https://github.com/o/r/releases/download/x/a.apk',
        size: 59900000,
        sha256: 'a' * 64,
      ),
    );

UpdateState downloading(double progress,
        {bool reconnecting = false, ReleaseInfo? release}) =>
    UpdateState(
      status: UpdateStatus.downloading,
      release: release ?? offered(),
      progress: progress,
      receivedBytes: (59900000 * progress).round(),
      totalBytes: 59900000,
      bytesPerSecond: 4200000,
      etaSeconds: 8,
      reconnecting: reconnecting,
    );

/// Every state the screens have a look for.
Map<String, UpdateState> everyState() {
  final r = offered();
  final checked = DateTime.utc(2026, 10, 20, 11);
  UpdateState on(UpdateStatus status, {double progress = 0}) =>
      UpdateState(status: status, release: r, progress: progress);
  return {
    'idle': const UpdateState(),
    'checking': const UpdateState(status: UpdateStatus.checking),
    'upToDate':
        UpdateState(status: UpdateStatus.upToDate, checkedAt: checked),
    'blocked': const UpdateState(
        status: UpdateStatus.upToDate, error: 'Needs Android 15'),
    'available': on(UpdateStatus.available),
    'downloading': downloading(0.42),
    'reconnecting': downloading(0.42, reconnecting: true),
    'verifying': on(UpdateStatus.verifying, progress: 1),
    'ready': on(UpdateStatus.ready, progress: 1),
    'installing': on(UpdateStatus.installing, progress: 1),
    'permission': on(UpdateStatus.needsPermission, progress: 1),
    'failed': UpdateState(
        status: UpdateStatus.failed,
        release: r,
        progress: 0.3,
        failedDuring: UpdateStatus.downloading,
        error: 'Your connection dropped.'),
    'offline': UpdateState(
        status: UpdateStatus.failed,
        failedDuring: UpdateStatus.checking,
        problem: UpdateProblem.offline,
        checkedAt: checked),
  };
}
