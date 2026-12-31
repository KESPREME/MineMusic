import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../widgets/picture_flight.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_press.dart';
import '../../motion/m3_spring_builder.dart';
import '../../player/m3_mini_host.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_foot_fade.dart';
import '../m3_page.dart';

/// Height of the small bar a header collapses into, below the status bar.
const double kM3DetailBar = 64;

/// The most of the screen's height a square cover takes.
const double _coverShare = .3;

/// Whether songs of a list are what is playing.
({bool here, bool playing}) m3PlayingHere(
    BuildContext context, List<String> ids, String? playlistId) {
  return context.select<MusicProvider, ({bool here, bool playing})>((p) {
    final current = p.currentTrack?.id;
    final here = current != null &&
        (playlistId == null || p.currentPlaylistId == playlistId) &&
        ids.contains(current);
    return (here: here, playing: here && p.isPlaying);
  });
}

/// The page under every album, artist and playlist: a large cover, the names,
/// a row of buttons, then [slivers]. Scrolled, a small bar takes over.
class M3DetailFrame extends StatefulWidget {
  const M3DetailFrame({
    super.key,
    required this.title,
    required this.cover,
    this.coverSharp,
    this.coverNow,
    this.coverAlignment = Alignment.center,
    this.wideCover = false,
    this.coverFoot,
    this.byline,
    this.onByline,
    this.facts,
    this.buttons = const [],
    this.playing = false,
    this.onPlay,
    required this.slivers,
    this.controller,
    this.bar,
    this.floating,
  });

  final String title;

  /// Fills the box it is given. Where a tile's picture flies here, this is
  /// where it lands.
  final Widget cover;

  /// The sharper picture [cover] ends up showing.
  final ImageProvider? coverSharp;

  /// Another photo that [cover] has gone over to since the page arrived.
  final ImageProvider? coverNow;

  /// Where [cover] crops a picture that does not fit its box.
  final Alignment coverAlignment;

  /// A portrait from edge to edge, instead of a square.
  final bool wideCover;

  /// Stands on the foot of a wide cover, and says the title itself: no line
  /// of it follows below.
  final Widget? coverFoot;
  final String? byline;
  final VoidCallback? onByline;
  final String? facts;
  final List<Widget> buttons;

  /// Whether this page is what is sounding.
  final bool playing;

  /// The small bar's play button; null for none.
  final VoidCallback? onPlay;
  final List<Widget> slivers;
  final ScrollController? controller;

  /// Takes the place of the small bar, such as while picking songs.
  final Widget? bar;

  /// Over the foot of the page, above the mini player.
  final Widget? floating;

  @override
  State<M3DetailFrame> createState() => _M3DetailFrameState();
}

class _M3DetailFrameState extends State<M3DetailFrame> {
  ScrollController? _own;
  ScrollController get _scroll =>
      widget.controller ?? (_own ??= ScrollController());
  final ValueNotifier<bool> _collapsed = ValueNotifier(false);
  double _threshold = double.infinity;

  /// The page's own Play button has gone under the bar: the bar's stands in.
  final ValueNotifier<bool> _playGone = ValueNotifier(false);
  final GlobalKey _buttons = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _own?.dispose();
    _collapsed.dispose();
    _playGone.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    _collapsed.value = _scroll.offset > _threshold;
    final row = _buttons.currentContext?.findRenderObject();
    if (row is! RenderBox || !row.attached) {
      _playGone.value = _collapsed.value;
      return;
    }
    // By where it stands in the page: this is called before the frame that
    // moves it. The first line only, should the buttons take two.
    final foot =
        RenderAbstractViewport.of(row).getOffsetToReveal(row, 0).offset -
            _scroll.offset +
            math.min(row.size.height, 56);
    _playGone.value = _collapsed.value &&
        foot <= MediaQuery.paddingOf(context).top + kM3DetailBar + 8;
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final media = MediaQuery.of(context);
    final top = media.padding.top;
    // A page a tile opened arrives in turn: its ground, the picture, the rest.
    final flight = PictureFlightScope.maybeOf(context);

    return Scaffold(
      backgroundColor:
          flight == null ? scheme.surface : Colors.transparent,
      body: M3FootFade(child: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth;
        final Widget cover;
        final double coverEnd;
        if (widget.wideCover) {
          final height = math.min(wide / .95, box.maxHeight * .55);
          coverEnd = height;
          const corners = BorderRadius.vertical(
              bottom: Radius.circular(M3Corners.extraLarge));
          cover = SizedBox(
            width: wide,
            height: height,
            child: PictureTarget(
              corners: corners,
              alignment: widget.coverAlignment,
              sharp: widget.coverSharp,
              another: widget.coverNow,
              child: ClipRRect(borderRadius: corners, child: widget.cover),
            ),
          );
        } else {
          // Small enough for the names, the buttons and the first songs to
          // be on the first screen, and narrow enough to stand beside the
          // back button rather than under it.
          final side = math.max(
              120.0,
              math.min(
                  math.min(wide - 144, media.size.height * _coverShare),
                  360.0));
          coverEnd = top + 8 + side;
          cover = Padding(
            padding: EdgeInsets.only(top: top + 8),
            child: Center(
              child: SizedBox.square(
                dimension: side,
                child: PictureTarget(
                  corners: BorderRadius.circular(M3Corners.extraLarge),
                  alignment: widget.coverAlignment,
                  sharp: widget.coverSharp,
                  another: widget.coverNow,
                  child: ClipRRect(
                    borderRadius:
                        BorderRadius.circular(M3Corners.extraLarge),
                    child: widget.cover,
                  ),
                ),
              ),
            ),
          );
        }
        final foot = widget.wideCover ? widget.coverFoot : null;
        // The title has gone under the bar.
        _threshold =
            coverEnd - top - kM3DetailBar + (foot == null ? 48 : -40);

        return Stack(
          children: [
            if (flight != null) ...[
              Positioned.fill(
                  child: FlightGround(() => flight.ground(scheme.surface))),
              Positioned.fill(child: FlyingPicture(flight)),
            ],
            CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: foot == null
                      ? ExcludeSemantics(child: cover)
                      : Stack(
                          children: [
                            ExcludeSemantics(child: cover),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: PictureStage(
                                index: kStageOverPicture,
                                child: ClipRRect(
                                  borderRadius: const BorderRadius.vertical(
                                      bottom: Radius.circular(
                                          M3Corners.extraLarge)),
                                  child: foot,
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        kM3PageSide, 12, kM3PageSide, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PictureStage(
                          index: kStageTitle,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                        if (foot == null)
                          Semantics(
                            header: true,
                            child: Text(
                              widget.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: (widget.wideCover
                                      ? type.emphasized.headlineLarge!
                                      : type.emphasized.headlineMedium!)
                                  .copyWith(color: scheme.onSurface),
                            ),
                          ),
                        if (widget.byline case final line?)
                          _Byline(line, onTap: widget.onByline),
                        if (widget.facts case final line?)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              line,
                              style: type.baseline.bodyMedium!.copyWith(
                                  color: scheme.onSurfaceVariant),
                            ),
                          ),
                            ],
                          ),
                        ),
                        if (widget.buttons.isNotEmpty)
                          PictureStage(
                            index: kStageButtons,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Wrap(
                                key: _buttons,
                                spacing: 4,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: widget.buttons,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ...PictureStage.slivers(context, widget.slivers),
                if (widget.floating != null)
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                const M3PageEnd(),
              ],
            ),
            // The clock stays readable over any cover. The back arrow has a
            // ground of its own.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: widget.wideCover ? top + 32 : top + 8,
              child: IgnorePointer(
                child: PictureStage(
                  index: kStageOverPicture,
                  child: DecoratedBox(
                  key: const ValueKey('detail_scrim'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        // A face is not to be lost in it.
                        for (final alpha in widget.wideCover
                            ? const [.6, .4, .0]
                            : const [.9, .65, .0])
                          scheme.surface.withValues(alpha: alpha),
                      ],
                      stops: const [0, .5, 1],
                    ),
                  ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: top + kM3DetailBar,
              child: PictureStage(
                index: kStageOverPicture,
                touchable: true,
                child: widget.bar ?? _bar(context, top),
              ),
            ),
            if (widget.floating case final floating?)
              Positioned(
                left: 0,
                right: 0,
                bottom: media.padding.bottom,
                child: MediaQuery.removePadding(
                    context: context, removeBottom: true, child: floating),
              ),
          ],
        );
      })),
    );
  }

  Widget _bar(BuildContext context, double top) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: _collapsed,
      builder: (context, collapsed, _) => M3SpringBuilder(
        target: collapsed ? 1 : 0,
        spring: (m) => m.effectsDefault,
        builder: (context, t, _) {
          final shown = t.clamp(0.0, 1.0);
          return ColoredBox(
            color: scheme.surfaceContainer.withValues(alpha: shown),
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, top, 8, 0),
              child: Row(
                children: [
                  M3IconButton(
                    icon: Icons.arrow_back_rounded,
                    semanticLabel: 'Back',
                    variant: M3IconButtonVariant.tonal,
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Opacity(
                        opacity: shown,
                        child: ExcludeSemantics(
                          excluding: !collapsed,
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type.emphasized.titleLarge!
                                .copyWith(color: scheme.onSurface),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.onPlay != null)
                    ValueListenableBuilder<bool>(
                      valueListenable: _playGone,
                      child: M3IconButton(
                        icon: widget.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        semanticLabel: widget.playing ? 'Pause' : 'Play',
                        variant: M3IconButtonVariant.filled,
                        onPressed: widget.onPlay,
                      ),
                      builder: (context, there, button) => IgnorePointer(
                        ignoring: !there,
                        child: ExcludeSemantics(
                          excluding: !there,
                          child: M3SpringBuilder(
                            target: there ? 1 : 0,
                            spring: (m) => m.effectsDefault,
                            builder: (context, t, _) => Opacity(
                                opacity: t.clamp(0.0, 1.0), child: button),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The artist or owner: a full target when it leads somewhere.
class _Byline extends StatelessWidget {
  const _Byline(this.text, {this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: M3Type.of(context)
          .emphasized
          .titleMedium!
          .copyWith(color: onTap == null ? scheme.onSurface : scheme.primary),
    );
    if (onTap == null) {
      return Padding(padding: const EdgeInsets.only(top: 4), child: label);
    }
    return M3Press(
      onTap: onTap,
      semanticLabel: text,
      builder: (context, pressed, states) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          heightFactor: 1,
          child: ExcludeSemantics(child: label),
        ),
      ),
    );
  }
}
