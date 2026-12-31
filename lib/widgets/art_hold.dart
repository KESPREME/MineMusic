import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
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

  @override
  State<ArtHold<T>> createState() => _ArtHoldState<T>();
}

class _ArtHoldState<T> extends State<ArtHold<T>> {
  late T _shown;
  late String _shownId;
  int _skip = 0;

  String? _awaited;
  _ArtRead? _reading;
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
    if (widget.identity == _shownId) {
      // The same picture: nothing to wait for.
      _stop();
      _shown = widget.value;
      _shownId = widget.identity;
    } else if (widget.identity != _awaited) {
      _stop();
      _awaited = widget.identity;
      _updating = true;
      // Kept before it starts: one in memory answers, and is let go of, at once.
      final reading = _reading = _ArtRead(createLocalImageConfiguration(context),
          widget.identity, widget.providers(widget.value), _arrive);
      reading.start();
      _updating = false;
      if (_awaited != null) {
        _patience = Timer(Motion.artPatience, () => _arrive(0));
      }
    }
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

  void _stop() {
    _reading?.drop();
    _reading = null;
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

/// Has the picture of what comes next read before it is wanted, through the
/// providers it will be drawn with, so that the change to it has nothing to
/// wait for. It draws [child] and nothing of its own, and holds one picture.
class ArtAhead<T> extends StatefulWidget {
  const ArtAhead({
    super.key,
    required this.next,
    required this.identity,
    required this.providers,
    required this.child,
  });

  /// What comes next, while that is known.
  final ValueListenable<T?> next;

  /// As [ArtHold.identity] and [ArtHold.providers], of what comes next.
  final String Function(T next) identity;
  final List<ImageProvider> Function(T next) providers;

  final Widget child;

  @override
  State<ArtAhead<T>> createState() => _ArtAheadState<T>();
}

class _ArtAheadState<T> extends State<ArtAhead<T>> {
  String? _identity;
  _ArtRead? _reading;

  @override
  void initState() {
    super.initState();
    widget.next.addListener(_read);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _read();
  }

  @override
  void didUpdateWidget(ArtAhead<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.next, widget.next)) {
      oldWidget.next.removeListener(_read);
      widget.next.addListener(_read);
    }
    // A picture not to be had before may be now.
    _read();
  }

  void _read() {
    final next = widget.next.value;
    // Nothing named: what was read is still the last word.
    if (next == null) return;
    final identity = widget.identity(next);
    if (identity == _identity) return;
    final providers = widget.providers(next);
    if (providers.isEmpty) return;
    _identity = identity;
    _reading?.drop();
    _reading = _ArtRead(
        createLocalImageConfiguration(context), identity, providers, (_) {})
      ..start();
  }

  @override
  void dispose() {
    widget.next.removeListener(_read);
    _reading?.drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The time, for a test to move.
@visibleForTesting
DateTime Function() artHoldNow = DateTime.now;

/// One reading of a picture, through [_providers], best first.
class _ArtRead {
  _ArtRead(this._configuration, this._identity, this._providers, this._onRead);

  final ImageConfiguration _configuration;
  final String _identity;
  final List<ImageProvider> _providers;

  /// How many providers failed on the way; 0 too when all of them did.
  final void Function(int skip) _onRead;

  /// Where the answer was found for a picture whose first links fail, and
  /// when, so that the next reading of it does not wait for them to fail again.
  /// Not for long: the better link may only have been out of reach.
  static final Map<String, (int, DateTime)> _answered = {};
  static const int _remembered = 50;
  static const Duration _trusted = Duration(minutes: 2);

  ImageStream? _stream;
  ImageStreamListener? _listener;

  void start() {
    var known = 0;
    if (_answered[_identity] case (final at, final since)?) {
      if (artHoldNow().difference(since) < _trusted) {
        known = at;
      } else {
        _answered.remove(_identity);
      }
    }
    _read(known < _providers.length ? known : 0);
  }

  void _read(int at) {
    if (at >= _providers.length) return _onRead(0);
    final stream = _providers[at].resolve(_configuration);
    final listener = ImageStreamListener(
      (info, _) {
        info.dispose();
        if (at > 0) {
          _answered.putIfAbsent(_identity, () => (at, artHoldNow()));
          if (_answered.length > _remembered) {
            _answered.remove(_answered.keys.first);
          }
        }
        _onRead(at);
      },
      onError: (_, __) {
        drop();
        _read(at + 1);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  /// Lets go of the picture and of anything still to come.
  void drop() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }
}
