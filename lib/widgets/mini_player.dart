import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';

import '../core/navigation/root_navigator.dart';
import '../design/glass/chrome_glass.dart';
import '../design/tokens/motion.dart';
import '../theme/app_font.dart';
import '../models/track.dart';
import '../providers/music_provider.dart';
import '../screens/themed_now_playing_screen.dart';
import '../utils/color_utils.dart';
import '../utils/app_image_cache.dart';
import 'covered_gate.dart';
import 'jelly_press.dart';
import 'player_dock.dart';
import 'seek_zone.dart';
import 'track_swap.dart';
import 'art_placeholder.dart';

/// Floating liquid-glass mini player matching Muzo sizing (Image 2)
/// with Previous, Play/Pause, Next inline controls and soft dynamic
/// album-art color leakage (Image 3).
class MiniPlayer extends StatelessWidget {
  final VoidCallback? onExpand;
  const MiniPlayer({this.onExpand, super.key});

  @override
  Widget build(BuildContext context) {
    // Only what the pill shows. It used to be a Consumer of the whole provider,
    // so every notification anywhere (downloads, search, home feed, lyrics)
    // rebuilt the glass lens and its children. The progress line listens to
    // the position stream on its own.
    context.select<MusicProvider, Object?>((p) => (
          p.currentTrack,
          p.isPlaying,
          p.paletteGenerator,
          p.duration,
        ));
    final musicProvider = context.read<MusicProvider>();
    final currentTrack = musicProvider.currentTrack;
    if (currentTrack == null) {
      return const SizedBox.shrink();
    }
    return RepaintBoundary(
      child: _PillBody(musicProvider: musicProvider, onExpand: onExpand),
    );
  }
}

/// The pill's hairline progress bar.
///
/// Its own widget so the cover flag (see [CoveredScope]) rebuilds this and
/// nothing else. While the open player sits on top, the pill is not drawn, and
/// listening to the position would rebuild a bar nobody can see five times a
/// second; unsubscribing keeps the last value, and it catches up on the first
/// reading after the pill is uncovered.
///
/// The line is drawn from whole seconds, so it rebuilds on a change of second
/// and not on every position reading (about five a second): a rebuild of an
/// identical bar still schedules a frame that re-rasterises the whole scene,
/// glass lens included.
class _PillProgress extends StatefulWidget {
  const _PillProgress({
    required this.musicProvider,
    required this.accent,
    required this.radius,
  });

  final MusicProvider musicProvider;
  final Color accent;
  final double radius;

  @override
  State<_PillProgress> createState() => _PillProgressState();
}

class _PillProgressState extends State<_PillProgress> {
  /// The position's whole seconds: all the bar draws.
  late int _seconds = widget.musicProvider.position.inSeconds;

  /// The song [_seconds] was last checked against.
  String? _trackId;
  StreamSubscription<Duration>? _positions;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen();
  }

  @override
  void didUpdateWidget(_PillProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.musicProvider != widget.musicProvider) _listen();
  }

  /// Listens unless covered. Called when the cover flag flips (it is the only
  /// inherited dependency) or the provider changes.
  void _listen() {
    _positions?.cancel();
    _positions = CoveredScope.of(context)
        ? null
        : widget.musicProvider.positionStream.listen(_onPosition);
  }

  void _onPosition(Duration position) {
    final seconds = position.inSeconds;
    if (seconds != _seconds) setState(() => _seconds = seconds);
  }

  @override
  void dispose() {
    _positions?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final musicProvider = widget.musicProvider;
    final duration = musicProvider.duration;
    final trackId = musicProvider.currentTrack?.id;
    final covered = CoveredScope.of(context);
    if (trackId != _trackId) {
      _trackId = trackId;
      // A transition moved on: the reading held is the old song's, and the new
      // length under it would put the line somewhere neither song is.
      if (musicProvider.sessionHandover.value?.toId == trackId) {
        _seconds = musicProvider.position.inSeconds;
      }
    }
    double progress = 0.0;
    if (duration.inSeconds > 0) {
      progress = (_seconds / duration.inSeconds).clamp(0.0, 1.0);
    }

    // The same transition zone as the player's scrubber: the last stretch is
    // tinted, and the fill is dyed as it passes through.
    return SeekZoneHost(
      upcoming: musicProvider.upcomingMix,
      ui: musicProvider.transitionState,
      totalMs: duration.inMilliseconds,
      mixColor: widget.accent,
      handover: musicProvider.sessionHandover,
      trackId: trackId,
      fraction: progress,
      enabled: !covered,
      seeks: musicProvider.seekEvents,
      builder: (context, zone) => SizedBox(
        height: 2,
        width: double.infinity,
        child: ClipRRect(
          borderRadius: BorderRadius.vertical(
            bottom: Radius.circular(widget.radius),
          ),
          child: CustomPaint(
            painter: _HairlinePainter(
              progress: progress,
              fill: Color.lerp(Colors.white, widget.accent, 0.75)!,
              zone: zone,
            ),
          ),
        ),
      ),
    );
  }
}

/// The pill's 2 px progress line: an empty track, the transition's stretch of
/// it, and the played fill (dyed across that stretch).
class _HairlinePainter extends CustomPainter {
  _HairlinePainter({
    required this.progress,
    required this.fill,
    required this.zone,
  }) : super(repaint: zone.repaint);

  final double progress;
  final Color fill;
  final SeekZoneFrame zone;

  @override
  void paint(Canvas canvas, Size size) {
    final track = Offset.zero & size;
    canvas.drawRect(track, Paint()..color = Colors.white.withValues(alpha: 0.07));
    // The same baton pass as the player's scrubber, on two pixels.
    final baton = zone.baton;
    if (baton != null) {
      SeekZonePaint.baton(canvas, track, baton, fraction: progress, fill: fill);
      return;
    }
    SeekZonePaint.under(canvas, track, zone);
    if (progress > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width * progress, size.height),
        SeekZonePaint.fillPaint(track, zone, fill),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HairlinePainter old) =>
      old.progress != progress || old.fill != fill || old.zone != zone;
}

/// How the pill arrives when it floats on its own (not hosted in the tab bar):
/// it rises from below the bottom edge of the screen over 280 ms. Slide only,
/// with no fade, because a translucent layer above the glass lens flattens it
/// (CONTEXT invariant 17), and starting below the edge means nothing pops in at
/// full strength. Under reduce motion, and when [animate] is false, it is just
/// there.
@visibleForTesting
class MiniPillEntrance extends StatelessWidget {
  const MiniPillEntrance({super.key, required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: animate ? 0.0 : 1.0, end: 1.0),
      duration: Motion.resolve(context, const Duration(milliseconds: 280)),
      curve: Motion.enter,
      builder: (context, t, child) =>
          SlideOffBottom(progress: 1 - t, child: child!),
      child: child,
    );
  }
}

class _PillBody extends StatelessWidget {
  const _PillBody({required this.musicProvider, this.onExpand});

  final MusicProvider musicProvider;
  final VoidCallback? onExpand;

  void _openFullPlayer(BuildContext context) {
    final currentTrack = musicProvider.currentTrack;
    if (currentTrack == null) return;
    if (onExpand != null) {
      onExpand!();
      return;
    }
    try {
      Provider.of<MusicProvider>(context, listen: false).setPlayerExpanded(true);
      return;
    } catch (_) {}
    Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            ThemedNowPlayingScreen(track: currentTrack),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          const begin = Offset(0.0, 1.0);
          const end = Offset.zero;
          const curve = Curves.easeOutCubic;
          var tween =
              Tween(begin: begin, end: end).chain(CurveTween(curve: curve));
          return SlideTransition(
            position: animation.drive(tween),
            child: child,
          );
        },
        transitionDuration: const Duration(milliseconds: 280),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentTrack = musicProvider.currentTrack!;
    final theme = Theme.of(context);
    final palette = musicProvider.paletteGenerator;
    final vibrantColor = ColorUtils.getVibrantAccent(palette, theme.colorScheme.primary);

    final placement = lgw.GlassTabBarAccessoryPlacementScope.of(context);
    final isInline = placement == lgw.GlassTabBarAccessoryPlacement.inline;
    // Always true: of() falls back to `expanded`, never null, so the floating
    // copy in GlobalMusicOverlay is laid out as hosted too (no 16 dp inset, no
    // entrance). Kept as it looks today.
    // ignore: unnecessary_null_comparison
    final isHostedInTabBar = placement != null;
    final glassSpec = ChromeGlassSpec.of(context);

    final outerPadding = isHostedInTabBar
        ? EdgeInsets.zero
        : const EdgeInsets.symmetric(horizontal: 16.0);
    const double pillRadius = 26.0;

    return MiniPillEntrance(
      animate: !isHostedInTabBar,
      child: Padding(
        padding: outerPadding,
        child: _PressSquish(
          onTap: () => _openFullPlayer(context),
          onHorizontalDragEnd: (details) {
            final vel = details.primaryVelocity;
            if (vel != null) {
              if (vel < -200) {
                musicProvider.skipToNext();
              } else if (vel > 200) {
                musicProvider.skipToPrevious();
              }
            }
          },
          // An upward pull brings the player up under the finger (the overlay
          // follows it through the dock); without an overlay, a fling opens it.
          onVerticalDragUpdate: (details) =>
              PlayerDock.instance.onPull?.call(details.primaryDelta ?? 0),
          onVerticalDragEnd: (details) {
            final vel = details.primaryVelocity;
            final pullEnd = PlayerDock.instance.onPullEnd;
            if (pullEnd != null) {
              pullEnd(vel ?? 0);
            } else if (vel != null && vel < -200) {
              _openFullPlayer(context);
            }
          },
          child: SizedBox(
            height: 52.0, // Aligns with 52dp tab and search circle height
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                begin: vibrantColor,
                end: vibrantColor,
              ),
              duration: Motion.colour,
              curve: Motion.standard,
              builder: (context, animColor, _) {
                final activeVibrant = animColor ?? vibrantColor;
                return LiquidGlassLens(
                  key: const ValueKey('mini_player_lens'),
                  style: LiquidGlassStyle(
                    shape: LiquidGlassShape.continuousRoundedRectangle(
                      cornerRadius: pillRadius,
                      borderWidth: 0.85,
                      borderColor: Color.lerp(
                        Colors.white.withValues(alpha: 0.18),
                        activeVibrant,
                        0.22,
                      ),
                      lightDirection: 135.0,
                      lightIntensity: 1.15,
                    ),
                    appearance: LiquidGlassAppearance(
                      color: glassSpec.lensTint,
                      blur: LiquidGlassBlur(
                          sigmaX: glassSpec.lensBlur, sigmaY: glassSpec.lensBlur),
                      saturation: glassSpec.frosted ? 1.0 : 1.15,
                    ),
                    // Frosted: lite glass (frost + tint + rim) with no
                    // refraction shader. The lens is the one piece of chrome
                    // that does not go through lgw, so it needs its own switch.
                    liteGlass: glassSpec.lensLite,
                    refraction: const LiquidGlassRefraction(
                      distortion: 0.08,
                      distortionWidth: 24,
                      magnification: 1.02,
                      chromaticAberration: 0.002,
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(pillRadius),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 16,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(pillRadius),
                      child: Stack(
                        children: [
                          // ── Soft Color Flowing & Leaking ──
                          // 1. Soft radial bloom leaking from album art on the left
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(pillRadius),
                                gradient: RadialGradient(
                                  center: const Alignment(-0.85, -0.2),
                                  radius: 1.45,
                                  colors: [
                                    activeVibrant.withValues(alpha: 0.28),
                                    activeVibrant.withValues(alpha: 0.14),
                                    activeVibrant.withValues(alpha: 0.04),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.32, 0.68, 1.0],
                                ),
                              ),
                            ),
                          ),

                          // 2. Soft horizontal ambient wash bleeding across pill
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(pillRadius),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    activeVibrant.withValues(alpha: 0.12),
                                    activeVibrant.withValues(alpha: 0.03),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.40, 0.85],
                                ),
                              ),
                            ),
                          ),

                          // ── Pill Content (Artwork + Metadata + Controls) ──
                          Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 200),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  transitionBuilder: (child, animation) =>
                                      FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                                  child: isInline
                                      ? _buildInlineContent(
                                          currentTrack, musicProvider)
                                      : _buildExpandedContent(
                                          currentTrack, musicProvider),
                                ),
                              ),

                              // Thin bottom progress bar (only in expanded mode)
                              if (!isInline)
                                RepaintBoundary(
                                  child: _PillProgress(
                                    musicProvider: musicProvider,
                                    accent: activeVibrant,
                                    radius: pillRadius,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// The cover, changing with the title when a transition moves the session on.
  Widget _cover(Track track, MusicProvider musicProvider, double size) {
    final handover = musicProvider.sessionHandover.value;
    return CoverDissolve(
      identity: handover?.serial,
      animate: handover?.toId == track.id,
      child: _pillArt(track.albumArtUrl, size),
    );
  }

  Widget _buildInlineContent(Track currentTrack, MusicProvider musicProvider) {
    return Padding(
      key: const ValueKey('mini_inline_content'),
      padding: const EdgeInsets.symmetric(horizontal: 8.0),
      child: Row(
        children: [
          // Compact 32x32 rounded album art thumbnail (the dock's landing spot)
          DockMiniArt(
            corner: 8.0,
            child: ClipRRect(
            borderRadius: BorderRadius.circular(8.0),
            child: _cover(currentTrack, musicProvider, 32),
          ),
          ),
          const SizedBox(width: 8),

          // Track title only (bold, Plus Jakarta Sans, single line with ellipsis)
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TrackTextSwap(
                identity: currentTrack.id,
                child: Text(
                  currentTrack.trackName,
                  style: AppFont.style(
                    fontSize: 13.0,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),

          // Play / Pause button
          Semantics(
            label: musicProvider.isPlaying ? 'Pause' : 'Play',
            button: true,
            child: _MiniGlyph(
              icon: musicProvider.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              target: 36,
              size: 28,
              onTap: () {
                if (musicProvider.isPlaying) {
                  musicProvider.pauseTrack();
                } else {
                  musicProvider.resumeTrack();
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedContent(Track currentTrack, MusicProvider musicProvider) {
    return Padding(
      key: const ValueKey('mini_expanded_content'),
      padding: const EdgeInsets.only(
        left: 10.0,
        right: 8.0,
      ),
      child: Row(
        children: [
          // Rounded album art thumbnail (the open player's artwork docks here)
          DockMiniArt(
            corner: 10.0,
            child: ClipRRect(
            borderRadius: BorderRadius.circular(10.0),
            child: _cover(currentTrack, musicProvider, 36),
          ),
          ),
          const SizedBox(width: 10),

          // Track title & artist in Plus Jakarta Sans
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TrackTextSwap(
                  identity: currentTrack.id,
                  child: Text(
                    currentTrack.trackName,
                    style: AppFont.style(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: -0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 1),
                TrackTextSwap(
                  identity: currentTrack.id,
                  lag: 0.18,
                  child: Text(
                    currentTrack.artistName,
                    style: AppFont.style(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.65),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),

          // Inline Controls: Previous, Play/Pause, Next
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: 'Previous track',
                button: true,
                child: _MiniGlyph(
                  icon: Icons.skip_previous_rounded,
                  target: 32,
                  size: 22,
                  onTap: musicProvider.skipToPrevious,
                ),
              ),
              const SizedBox(width: 2),
              Semantics(
                label: musicProvider.isPlaying ? 'Pause' : 'Play',
                button: true,
                child: _MiniGlyph(
                  icon: musicProvider.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  target: 36,
                  size: 28,
                  onTap: () {
                    if (musicProvider.isPlaying) {
                      musicProvider.pauseTrack();
                    } else {
                      musicProvider.resumeTrack();
                    }
                  },
                ),
              ),
              const SizedBox(width: 2),
              Semantics(
                label: 'Next track',
                button: true,
                child: _MiniGlyph(
                  icon: Icons.skip_next_rounded,
                  target: 32,
                  size: 22,
                  onTap: musicProvider.skipToNext,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A transport glyph inside the pill: flexes like the rest of the player's
/// controls. Its movement is a passive listener, so the pill's own swipe-to-skip
/// and pull-up keep every drag; only the tap is taken, as the IconButton did.
class _MiniGlyph extends StatelessWidget {
  const _MiniGlyph({
    required this.icon,
    required this.target,
    required this.size,
    required this.onTap,
  });

  final IconData icon;
  final double target;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return JellyPress(
      profile: JellyProfile.icon,
      haptic: JellyHaptic.selection,
      onTap: onTap,
      child: SizedBox(
        width: target,
        height: target,
        child: Icon(icon, color: Colors.white, size: size),
      ),
    );
  }
}

/// Scale-to-0.97 while pressed; springs back on release.
class _PressSquish extends StatefulWidget {
  const _PressSquish({
    required this.onTap,
    required this.onHorizontalDragEnd,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    required this.child,
  });

  final VoidCallback onTap;
  final GestureDragEndCallback onHorizontalDragEnd;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final Widget child;

  @override
  State<_PressSquish> createState() => _PressSquishState();
}

class _PressSquishState extends State<_PressSquish> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onHorizontalDragEnd: widget.onHorizontalDragEnd,
      onVerticalDragUpdate: widget.onVerticalDragUpdate,
      onVerticalDragEnd: widget.onVerticalDragEnd,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}


/// The pill's cover: a URL from the network cache, or a file on the device
/// (a local song's embedded cover, a download's saved art).
Widget _pillArt(String url, double size) {
  final placeholder = SizedBox.square(dimension: size, child: const ArtPlaceholder());
  if (url.isEmpty) return placeholder;
  if (!url.contains('://')) {
    final f = File(url);
    if (!f.existsSync()) return placeholder;
    return Image.file(
      f,
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: AppImageCache.thumbnailMemCache,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => placeholder,
    );
  }
  return CachedNetworkImage(
    imageUrl: url,
    width: size,
    height: size,
    memCacheWidth: AppImageCache.thumbnailMemCache,
    memCacheHeight: AppImageCache.thumbnailMemCache,
    fit: BoxFit.cover,
    fadeInDuration: const Duration(milliseconds: 150),
    errorWidget: (_, __, ___) => placeholder,
  );
}
