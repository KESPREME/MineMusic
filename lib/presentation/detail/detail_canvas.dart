import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../design/tokens/motion.dart';
import '../../services/canvas_resolution_service.dart';
import '../../services/innertube/innertube_service.dart';

/// The moving cover of an album page: one decoder, playing only while its
/// picture can be seen.
///
/// Every reason to stop is a flag, and the video runs when none is set: the open
/// player is over the page, another page is, the header has been scrolled off,
/// or the app is in the background.
class DetailCanvas extends ChangeNotifier with WidgetsBindingObserver {
  /// Test seam: replaces the lookup of an album's moving cover.
  @visibleForTesting
  static Future<String?> Function(String album, String artist)? debugResolve;

  VideoPlayerController? _controller;
  bool _started = false;
  bool _ready = false;
  bool _disposed = false;

  bool _playerCovers = false;
  bool _hidden = false;
  bool _covered = false;
  bool _scrolledAway = false;
  bool _background = false;
  Animation<double>? _above;

  /// The video, once it has a frame to show.
  VideoPlayerController? get video => _ready ? _controller : null;

  set playerCovers(bool value) {
    _playerCovers = value;
    _sync();
  }

  set scrolledAway(bool value) {
    if (value == _scrolledAway) return;
    _scrolledAway = value;
    _sync();
  }

  /// Call from `didChangeDependencies`: an opaque page on top mutes this page's
  /// tickers once it has arrived, and moves [ModalRoute.secondaryAnimation] from
  /// the start of its way in.
  void watchPage(BuildContext context) {
    _hidden = !TickerMode.valuesOf(context).enabled;
    final above = ModalRoute.of(context)?.secondaryAnimation;
    if (above != _above) {
      _above?.removeStatusListener(_onAbove);
      _above = above?..addStatusListener(_onAbove);
    }
    _covered = above != null && !above.isDismissed;
    _sync();
  }

  void _onAbove(AnimationStatus status) {
    _covered = status != AnimationStatus.dismissed;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed && state != AppLifecycleState.inactive;
    _sync();
  }

  bool get _wanted => !(_playerCovers || _hidden || _covered || _scrolledAway || _background);

  void _sync() {
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized) return;
    if (_wanted == c.value.isPlaying) return;
    (_wanted ? c.play() : c.pause()).ignore();
  }

  /// Looks the album's moving cover up and prepares it. Only the first call
  /// does anything.
  Future<void> start(String album, String artist) async {
    if (_started || _disposed || album.isEmpty) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
    try {
      final url = await (debugResolve ?? CanvasResolutionService.instance.resolveAlbumCanvas)(album, artist);
      if (_disposed || url == null || url.isEmpty) return;
      final c = _controllerFor(url);
      if (c == null) return;
      _controller = c;
      await c.initialize();
      if (_disposed) return;
      await c.setVolume(0.0);
      await c.setLooping(true);
      if (_disposed) return;
      c.addListener(_onFrame);
      _sync();
    } catch (e) {
      debugPrint('DetailCanvas: album canvas failed: $e');
    }
  }

  /// The position leaving zero is the first proof that frames are on the
  /// texture; until then the still cover stays alone.
  void _onFrame() {
    final c = _controller;
    if (c == null || _disposed || c.value.position <= Duration.zero) return;
    c.removeListener(_onFrame);
    _ready = true;
    notifyListeners();
  }

  VideoPlayerController? _controllerFor(String url) {
    final options = VideoPlayerOptions(mixWithOthers: true);
    final isLocal = url.startsWith('/') || url.startsWith('file://') || (url.length > 2 && url[1] == ':');
    if (isLocal) {
      return VideoPlayerController.file(File(url.replaceFirst('file://', '')), videoPlayerOptions: options);
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final ua = InnerTubeService.userAgentForStreamUrl(url);
    return VideoPlayerController.networkUrl(
      uri,
      videoPlayerOptions: options,
      httpHeaders: ua != null ? {'User-Agent': ua} : const {},
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _above?.removeStatusListener(_onAbove);
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onFrame);
    _controller?.dispose();
    super.dispose();
  }
}

/// [canvas] over the still cover, faded in when its first frame is ready.
class DetailCanvasLayer extends StatelessWidget {
  const DetailCanvasLayer({super.key, required this.canvas});

  final DetailCanvas canvas;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: canvas,
      builder: (context, _) {
        final c = canvas.video;
        if (c == null) return const SizedBox.shrink();
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Motion.resolve(context, Motion.emphasized),
          curve: Motion.enter,
          // Under the header's glass, never around it (CONTEXT invariant 17).
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: c.value.size.width,
              height: c.value.size.height,
              child: VideoPlayer(c),
            ),
          ),
        );
      },
    );
  }
}
