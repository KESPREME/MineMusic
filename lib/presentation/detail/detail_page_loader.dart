import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../providers/music_provider.dart';

/// Completes once a page has finished arriving: its route's entrance has run.
///
/// Work that would rebuild the page waits for this, so nothing lands in the
/// middle of the slide (PRINCIPLES P3).
class RouteEntrance {
  final Completer<void> _done = Completer<void>();
  Animation<double>? _animation;
  bool _attached = false;
  bool _disposed = false;

  /// Never completes if the page is closed before it arrived.
  Future<void> get done => _done.future;

  bool get arrived => _done.isCompleted;

  /// Call from `didChangeDependencies`. Only the first call does anything.
  void attach(BuildContext context) {
    if (_attached) return;
    _attached = true;
    final animation = ModalRoute.of(context)?.animation;
    // Read after the frame: a route is offstage for its first build (heroes are
    // being measured), and says it has already arrived.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      if (animation == null || animation.isCompleted) {
        _complete();
      } else {
        _animation = animation..addStatusListener(_onStatus);
      }
    });
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _complete();
  }

  void _complete() {
    _animation?.removeStatusListener(_onStatus);
    _animation = null;
    if (!_done.isCompleted) _done.complete();
  }

  void dispose() {
    _disposed = true;
    _animation?.removeStatusListener(_onStatus);
    _animation = null;
  }
}

/// One load for a detail page, applied once.
///
/// The request starts when [load] is called; its answer is handed over only when
/// the page has finished arriving, and only if it is still the answer to the
/// newest request (PRINCIPLES P5). An answer that is there at once (a cached
/// page) does not wait: it lands before the page has moved, so there is no
/// skeleton to see.
class DetailPageLoader<T> {
  DetailPageLoader({
    required this.entrance,
    required this.request,
    required this.apply,
    required this.fail,
  });

  final RouteEntrance entrance;
  final Future<T> Function() request;
  final void Function(T result) apply;
  final void Function(Object error) fail;

  int _generation = 0;
  Timer? _atOnceWindow;

  /// Starts a load. Whatever an earlier one answers from now on is dropped.
  void load() {
    final generation = ++_generation;
    // Closes after every answer that needed no waiting for anything.
    var atOnce = true;
    _atOnceWindow?.cancel();
    _atOnceWindow = Timer(Duration.zero, () => atOnce = false);
    Future<T> answer;
    try {
      answer = request();
    } catch (e, s) {
      answer = Future<T>.error(e, s);
    }
    answer.then<void>(
      (result) => _deliver(generation, atOnce, () => apply(result)),
      onError: (Object error) {
        debugPrint('DetailPageLoader: load failed: $error');
        return _deliver(generation, atOnce, () => fail(error));
      },
    );
  }

  Future<void> _deliver(int generation, bool atOnce, VoidCallback hand) async {
    if (!atOnce) await entrance.done;
    if (generation != _generation) return;
    hand();
  }

  void dispose() {
    _generation++;
    _atOnceWindow?.cancel();
  }
}

/// Calls [onBack] each time the app comes back online.
class ReconnectListener {
  ReconnectListener(this._provider, this.onBack)
      : _offline = _provider.isOfflineMode {
    _provider.addListener(_sync);
  }

  final MusicProvider _provider;
  final VoidCallback onBack;
  bool _offline;

  void _sync() {
    final offline = _provider.isOfflineMode;
    if (offline == _offline) return;
    _offline = offline;
    if (!offline) onBack();
  }

  void dispose() => _provider.removeListener(_sync);
}
