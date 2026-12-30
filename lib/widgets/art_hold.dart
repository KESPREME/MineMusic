import 'dart:async';

import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// Keeps the cover that is on screen until the next one can be drawn, so a
/// change of song is one change of picture: no empty tile in between, and never
/// the old cover again after the new one.
///
/// A picture that has not arrived after [Motion.artPatience], or cannot be
/// read, is handed to [builder] all the same, which then shows its placeholder.
class ArtHold<T> extends StatefulWidget {
  const ArtHold({
    super.key,
    required this.value,
    required this.identity,
    required this.providers,
    required this.builder,
    this.hold = true,
  });

  /// What the cover belongs to.
  final T value;

  /// The picture [value] wants: a change of it is what is waited for.
  final String identity;

  /// The providers [builder] would draw [value] through, best first. Read
  /// through the same ones, the picture is decoded once.
  final List<ImageProvider> Function(T value) providers;

  /// Draws [shown]. [skip] is how many of its providers failed on the way.
  final Widget Function(BuildContext context, T shown, int skip) builder;

  /// False where the change has its own picture of the old cover (a mix).
  final bool hold;

  @override
  State<ArtHold<T>> createState() => _ArtHoldState<T>();
}

class _ArtHoldState<T> extends State<ArtHold<T>> {
  late T _shown;
  late String _shownId;
  int _skip = 0;

  String? _awaited;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Timer? _patience;

  /// Inside [didUpdateWidget], where a picture already in memory answers: the
  /// build that follows shows it.
  bool _updating = false;

  @override
  void initState() {
    super.initState();
    _shown = widget.value;
    _shownId = widget.identity;
  }

  @override
  void didUpdateWidget(ArtHold<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hold || widget.identity == _shownId) {
      // The same picture, or nothing to wait for.
      if (widget.identity != _shownId) _skip = 0;
      _stop();
      _shown = widget.value;
      _shownId = widget.identity;
    } else if (widget.identity != _awaited) {
      _stop();
      _awaited = widget.identity;
      _updating = true;
      _read(widget.providers(widget.value), 0);
      _updating = false;
      if (_awaited != null) {
        _patience = Timer(Motion.artPatience, () => _arrive(0));
      }
    }
  }

  void _read(List<ImageProvider> providers, int at) {
    if (at >= providers.length) return _arrive(0);
    final stream = providers[at].resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (info, _) {
        info.dispose();
        _arrive(at);
      },
      onError: (_, __) {
        _detach();
        _read(providers, at + 1);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _arrive(int skip) {
    final id = _awaited;
    if (id == null) return;
    _stop();
    void show() {
      _shown = widget.value;
      _shownId = id;
      _skip = skip;
    }

    if (_updating) {
      show();
    } else if (mounted) {
      setState(show);
    }
  }

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _stop() {
    _detach();
    _patience?.cancel();
    _patience = null;
    _awaited = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _shown, _skip);
}
