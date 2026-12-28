// lib/widgets/blurred_backdrop.dart
//
// The player's blurred artwork wash, computed once per track instead of once
// per frame.
//
// WHY
//
// The backdrop was `ImageFiltered(blur 60)` over a full-screen, 1.6x-scaled
// image. A blur that large is a multi-pass GPU operation, and on Impeller there
// is no raster cache to remember its result: wrapping it in a RepaintBoundary
// saves the Dart side of repainting but not the GPU's. So the wash was
// re-blurred in full for EVERY frame the player drew - at display rate while a
// word-synced lyric sweeps - to produce the same picture.
//
// WHAT
//
// The picture never changes within a track, and it is so heavily blurred that it
// holds almost no detail: one pixel per 4 logical px on screen is far more than
// a sigma of 96 can resolve. So it is rendered ONCE into a small image
// (~1/16 of a screen's logical pixels), and each frame draws that image as a
// single textured quad.
//
// The bake replays the SAME operations the live widget did - same cover fit,
// same blur in the same coordinate space, same scale about the same origin -
// only at a smaller scale, so it is the same picture, not an approximation of
// its look. test/blurred_backdrop_test.dart compares the two pixel for pixel.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';
import '../utils/image_quality_utils.dart';

/// How many logical pixels one baked pixel covers (per axis).
///
/// The wash is blurred with an effective sigma of ~100 logical px, so its
/// finest feature is hundreds of pixels wide; 4 is a safety factor of ~25 over
/// what the blur can show. A larger cell would still be indistinguishable, but
/// the saving past this point is small and the margin is free.
const double kBackdropBakeCell = 4.0;

/// The source decoded for the wash. The blur removes everything finer than
/// ~100 logical px, so a 256px thumbnail carries all the information the result
/// has - and is a third of the memory of the hero's 800px decode.
const int kBackdropSourcePx = 256;

/// How many finished washes are kept for the next [BlurredBackdrop] that asks
/// for the same one. A wash is ~25-75 KB (a screen is ~1/16 of its pixels), so
/// this is a few hundred KB at most.
const int kBackdropBakeCacheSize = 4;

/// What makes one baked wash different from another: the artwork, the size it
/// was baked for (to the pixel) and the blur, scale and alignment applied.
typedef _BakeKey = (ImageProvider, int, int, double, double, Alignment);

/// The last few washes, newest last, shared by every [BlurredBackdrop].
///
/// The cache owns the images it holds; a widget takes its own `clone()`, so
/// evicting an entry never frees a picture that is still on screen.
class _BakeCache {
  final Map<_BakeKey, ui.Image> _entries = <_BakeKey, ui.Image>{};

  ui.Image? get(_BakeKey key) {
    final hit = _entries.remove(key);
    if (hit != null) _entries[key] = hit;
    return hit;
  }

  void put(_BakeKey key, ui.Image image) {
    _entries.remove(key)?.dispose();
    _entries[key] = image;
    while (_entries.length > kBackdropBakeCacheSize) {
      _entries.remove(_entries.keys.first)!.dispose();
    }
  }
}

final _BakeCache _bakeCache = _BakeCache();

/// Renders [source] as the player renders its backdrop - cover-fitted into
/// [size], blurred with [sigma], then scaled by [scale] about [alignment] - into
/// an image of `size / cell`.
///
/// The returned image is owned by the caller.
Future<ui.Image> bakeBlurredBackdrop({
  required ui.Image source,
  required Size size,
  required double sigma,
  required double scale,
  Alignment alignment = Alignment.center,
  double cell = kBackdropBakeCell,
}) async {
  final bw = (size.width / cell).ceil().clamp(1, 4096);
  final bh = (size.height / cell).ceil().clamp(1, 4096);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, bw.toDouble(), bh.toDouble()),
  );

  // Logical -> baked pixels. Each axis maps the box exactly onto the image, so
  // the result stretches back over the box with no residual scale.
  canvas.scale(bw / size.width, bh / size.height);

  // Transform.scale(scale, alignment): scale about the alignment point.
  final origin = alignment.alongSize(size);
  canvas.translate(origin.dx, origin.dy);
  canvas.scale(scale);
  canvas.translate(-origin.dx, -origin.dy);

  // ImageFiltered(blur) over SizedBox.expand(image, cover). The sigma lives in
  // the coordinate space of the layer, which the transform above scales - the
  // same way it scaled the live blur.
  final local = Offset.zero & size;
  canvas.saveLayer(
    local,
    Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
  );
  paintImage(
    canvas: canvas,
    rect: local,
    image: source,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
  );
  canvas.restore();

  final picture = recorder.endRecording();
  try {
    return await picture.toImage(bw, bh);
  } finally {
    picture.dispose();
  }
}

/// Local artwork files already seen to exist, so a build does not stat the disk
/// again for the same file. Only hits are kept: a file that is not there yet may
/// be written a moment later. Small on purpose; emptied when it fills.
final Set<String> _knownArtFiles = <String>{};

/// The artwork provider the wash is made from, or null when there is none.
///
/// Decoded small ([kBackdropSourcePx]) - and for a local file too, which used to
/// be decoded at its full resolution only to be blurred beyond recognition.
ImageProvider? backdropArtProvider(String albumArtUrl) {
  final art = ImageQualityUtils.getHighResArtwork(albumArtUrl);
  if (art.isEmpty) return null;
  if (!art.contains('://')) {
    final file = File(art);
    if (_knownArtFiles.contains(art) || file.existsSync()) {
      if (_knownArtFiles.length >= 32) _knownArtFiles.clear();
      _knownArtFiles.add(art);
      return ResizeImage(
        FileImage(file),
        width: kBackdropSourcePx,
        height: kBackdropSourcePx,
        policy: ResizeImagePolicy.fit,
      );
    }
  }
  return ResizeImage(
    CachedNetworkImageProvider(art),
    width: kBackdropSourcePx,
    height: kBackdropSourcePx,
    policy: ResizeImagePolicy.fit,
  );
}

/// A blurred, scaled wash of [image], baked once and drawn as one image.
///
/// Fills its parent. Changing [image] cross-fades to the new wash; the previous
/// one stays on screen until it is ready, so there is never an empty frame
/// between tracks.
class BlurredBackdrop extends StatefulWidget {
  const BlurredBackdrop({
    super.key,
    required this.image,
    required this.sigma,
    required this.scale,
    this.alignment = Alignment.center,
    this.fade = Motion.colour,
    this.opacity = 1.0,
    this.errorColor,
  }) : assert(opacity >= 0 && opacity <= 1);

  /// What to wash. Compared by value, so rebuilding with an equal provider is
  /// free.
  final ImageProvider image;
  final double sigma;
  final double scale;
  final Alignment alignment;
  final Duration fade;

  /// How opaque the whole wash is, cross-fade included - as if the backdrop were
  /// wrapped in `Opacity(opacity: ...)`, but folded into the paint of each image
  /// so there is no offscreen layer (see [crossFadeAlphas]).
  final double opacity;

  /// Shown when the image cannot be loaded.
  final Color? errorColor;

  @override
  State<BlurredBackdrop> createState() => _BlurredBackdropState();
}

class _BlurredBackdropState extends State<BlurredBackdrop> {
  ImageStream? _stream;
  ImageStreamListener? _listener;

  /// The decoded source, cloned so it outlives the image cache's entry. Kept
  /// for as long as the provider is the same, because a change of size needs to
  /// bake again.
  ui.Image? _source;
  Size? _size;
  Size? _bakedFor;

  ui.Image? _baked;

  /// Changes when the picture is a NEW wash (a new track), not on a re-bake of
  /// the same one at a new size - so only the former cross-fades.
  int _washId = 0;

  /// Bumped to abandon an in-flight bake.
  int _generation = 0;
  bool _failed = false;

  /// Images that were replaced while their fade-out may still be painting.
  final List<ui.Image> _retired = <ui.Image>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant BlurredBackdrop old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) {
      _resolve();
    } else if (old.sigma != widget.sigma ||
        old.scale != widget.scale ||
        old.alignment != widget.alignment) {
      _bakedFor = null;
      _maybeBake();
    }
  }

  @override
  void dispose() {
    _detach();
    _generation++;
    _source?.dispose();
    _baked?.dispose();
    for (final i in _retired) {
      i.dispose();
    }
    super.dispose();
  }

  void _detach() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    _listener = null;
    _stream = null;
  }

  ImageProvider? _resolved;

  void _resolve() {
    if (_resolved == widget.image) return;
    _resolved = widget.image;
    _detach();
    _source?.dispose();
    _source = null;
    _bakedFor = null;
    _failed = false;
    _washPending = true;
    _generation++;

    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        // One image is all this needs; letting go of the stream also lets go
        // of the cache's hold on the full-size decode.
        _source?.dispose();
        _source = info.image.clone();
        stream.removeListener(listener);
        if (identical(_stream, stream)) {
          _stream = null;
          _listener = null;
        }
        _maybeBake();
      },
      onError: (Object error, StackTrace? stack) {
        if (!mounted) return;
        setState(() => _failed = true);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);

    // A wash baked earlier for this artwork needs no source: show it now rather
    // than after the decode.
    final size = _size;
    if (size != null && !size.isEmpty) _adoptShared(size);
  }

  _BakeKey _keyFor(Size size) => (
        widget.image,
        size.width.round(),
        size.height.round(),
        widget.sigma,
        widget.scale,
        widget.alignment,
      );

  /// Takes the shared wash for [size], if one was baked. Changes fields only:
  /// the caller is inside a build, or calls setState itself.
  bool _adoptShared(Size size) {
    final shared = _bakeCache.get(_keyFor(size));
    if (shared == null) return false;
    _generation++; // abandons a bake still in flight
    final newWash = _baked == null || _washPending;
    final old = _baked;
    if (old != null) _retire(old);
    _baked = shared.clone();
    _bakedFor = size;
    if (newWash) _washId++;
    _washPending = false;
    return true;
  }

  void _maybeBake() {
    final size = _size;
    if (size == null || size.isEmpty) return;
    final done = _bakedFor;
    if (done != null &&
        (done.width - size.width).abs() < 1 &&
        (done.height - size.height).abs() < 1) {
      return;
    }
    if (_adoptShared(size)) {
      if (mounted) setState(() {});
      return;
    }
    final source = _source;
    if (source == null) return;
    _bakedFor = size;
    final generation = ++_generation;
    final newWash = _baked == null || _washPending;
    final key = _keyFor(size);
    bakeBlurredBackdrop(
      source: source,
      size: size,
      sigma: widget.sigma,
      scale: widget.scale,
      alignment: widget.alignment,
    ).then((image) {
      // Whoever asks for this wash next gets it for free, even if this widget
      // has moved on or gone.
      _bakeCache.put(key, image);
      if (!mounted || generation != _generation) return;
      setState(() {
        final old = _baked;
        if (old != null) _retire(old);
        _baked = image.clone();
        if (newWash) _washId++;
        _washPending = false;
      });
    }, onError: (Object _, StackTrace __) {
      if (mounted && generation == _generation) {
        setState(() => _failed = true);
      }
    });
  }

  /// True from a change of image until its first bake lands.
  bool _washPending = true;

  void _retire(ui.Image image) => _retired.add(image);

  /// Frees the replaced washes that no picture of the cross-fade holds any more.
  ///
  /// Not on a timer: a fade stands still while its tickers are off (a page under
  /// the open player), so how long an old picture is still drawn is not known.
  void _release(List<Widget> layers) {
    if (_retired.isEmpty) return;
    final held = <ui.Image?>{for (final w in layers) _fadingIn(w).pic.image};
    final free = <ui.Image>[
      for (final i in _retired)
        if (!held.contains(i)) i,
    ];
    if (free.isEmpty) return;
    _retired.removeWhere(free.contains);
    // After the frame: the RawImage that drew one of these is updated in it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final i in free) {
        i.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (_size != size) {
          _size = size;
          // A wash baked before is taken right here, so the first frame has it.
          // Otherwise, after this frame: baking starts a future, which must not
          // run inside layout.
          if (size.isEmpty || !_adoptShared(size)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _maybeBake();
            });
          }
        }
        final baked = _baked;
        final Widget child;
        if (_failed) {
          child = _Pic(
            key: const ValueKey<int>(-2),
            color: widget.errorColor ?? Colors.grey.shade900,
          );
        } else if (baked == null) {
          child = const _Pic(key: ValueKey<int>(-1));
        } else {
          child = _Pic(key: ValueKey<int>(_washId), image: baked);
        }
        return AnimatedSwitcher(
          duration: widget.fade,
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (pic, fade) =>
              _Fading(fade: fade, pic: pic as _Pic),
          layoutBuilder: (current, previous) {
            final layers = <Widget>[...previous, if (current != null) current];
            _release(layers);
            return _FadeStack(opacity: widget.opacity, layers: layers);
          },
          child: child,
        );
      },
    );
  }
}

/// One picture of the cross-fade, as data: the baked wash, or the flat colour
/// shown when the image cannot load, or neither (nothing yet).
///
/// Never built: [_FadeStack] reads it and draws it at the alpha its place in the
/// stack calls for, which is what lets a fade be folded into the paint.
class _Pic extends StatelessWidget {
  const _Pic({super.key, this.image, this.color});

  final ui.Image? image;
  final Color? color;

  bool get paints => image != null || color != null;

  Widget paint(double alpha) {
    final image = this.image;
    if (image != null) {
      return RawImage(
        image: image,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        opacity: alpha < 1 ? AlwaysStoppedAnimation<double>(alpha) : null,
      );
    }
    final color = this.color!;
    return ColoredBox(
      color: alpha < 1 ? color.withValues(alpha: color.a * alpha) : color,
    );
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// A [_Pic] and the clock of its fade, as [AnimatedSwitcher] hands them over.
/// Never built either.
class _Fading extends StatelessWidget {
  const _Fading({required this.fade, required this.pic});

  final Animation<double> fade;
  final _Pic pic;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The picture inside what [AnimatedSwitcher] hands its layout.
_Fading _fadingIn(Widget w) => (w is KeyedSubtree ? w.child : w) as _Fading;

/// Draws the pictures of a cross-fade, bottom to top, each at the alpha that
/// makes the stack come out as [opacity] applied to the whole of it
/// ([crossFadeAlphas]), without an offscreen layer.
///
/// Rebuilds only while a fade runs, and then only these few `RawImage`s.
class _FadeStack extends StatelessWidget {
  const _FadeStack({required this.opacity, required this.layers});

  final double opacity;

  /// What [AnimatedSwitcher] passes its layout: each [_Fading], wrapped in the
  /// [KeyedSubtree] it keys them with.
  final List<Widget> layers;

  @override
  Widget build(BuildContext context) {
    final shown = <(Key?, _Fading)>[];
    for (final w in layers) {
      final fading = _fadingIn(w);
      if (fading.pic.paints) shown.add((w.key, fading));
    }
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        for (final (_, fading) in shown) fading.fade,
      ]),
      builder: (context, _) {
        final alphas = crossFadeAlphas(opacity, <double>[
          for (final (_, fading) in shown) fading.fade.value,
        ]);
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            for (var i = 0; i < shown.length; i++)
              KeyedSubtree(key: shown[i].$1, child: shown[i].$2.pic.paint(alphas[i])),
          ],
        );
      },
    );
  }
}

/// The alpha to draw each picture of a cross-fade with ([fades] bottom to top,
/// each picture's own fade in 0..1), so that drawing them one by one over the
/// background (src-over) gives exactly what drawing the whole stack at [fades]
/// into a group and then the group at [opacity] gives.
///
/// This replaces an `Opacity` around the stack, which is a full-screen offscreen
/// layer for as long as two pictures overlap. Giving each picture `opacity *
/// fade` is NOT the same: the picture below shows through the one above, and
/// the background through both, by different amounts.
///
/// Working from the top down: the top picture is `opacity * fade`. A picture
/// below must leave, of what is under it, the same share the group would -
/// `opacity * fade * (what the group leaves over it) / (what the pictures drawn
/// so far leave over it)`. At [opacity] 1 that ratio is exactly 1, so every
/// picture keeps its own fade, as before.
@visibleForTesting
List<double> crossFadeAlphas(double opacity, List<double> fades) {
  final alphas = List<double>.filled(fades.length, 0);
  var groupLeaves = 1.0; // product of (1 - fade) of the pictures above
  var drawnLeaves = 1.0; // product of (1 - alpha) of the pictures above
  for (var i = fades.length - 1; i >= 0; i--) {
    // drawnLeaves hits 0 only at opacity 1 under a fully opaque picture: what is
    // below it is not seen at all.
    alphas[i] = drawnLeaves <= 0
        ? 0
        : opacity * fades[i] * (groupLeaves / drawnLeaves);
    groupLeaves *= 1 - fades[i];
    drawnLeaves *= 1 - alphas[i];
  }
  return alphas;
}
