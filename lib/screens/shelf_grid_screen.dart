import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';
import '../models/bitchord_page_models.dart';
import '../presentation/detail/detail_page_loader.dart';
import '../presentation/detail/detail_palette.dart';
import '../theme/app_font.dart';
import '../utils/app_image_cache.dart';
import '../utils/artwork_palette_resolver.dart';
import '../widgets/art_placeholder.dart';
import '../widgets/bitchord_detail/artwork_wash.dart';
import '../widgets/bitchord_detail/detail_glass.dart';
import '../widgets/bitchord_detail/shelf_carousel.dart' show openDetailShelfItem;
import '../widgets/home_sections.dart' show PressableScale;

/// Every item of a shelf as a grid ("Show all"), in the detail pages' own
/// language: the wash behind it, a large title that scrolls away into the bar.
class ShelfGridScreen extends StatefulWidget {
  const ShelfGridScreen({super.key, required this.shelf, this.artistNameHint});

  final DetailShelf shelf;
  final String? artistNameHint;

  @override
  State<ShelfGridScreen> createState() => _ShelfGridScreenState();
}

class _ShelfGridScreenState extends State<ShelfGridScreen> with TickerProviderStateMixin {
  static const double _gutter = 20;
  static const double _gap = 14;

  final ScrollController _scroll = ScrollController();
  final RouteEntrance _entrance = RouteEntrance();
  late final DetailPalette _palette = DetailPalette(_entrance);
  late final DetailPaletteFade _colours;

  @override
  void initState() {
    super.initState();
    for (final item in widget.shelf.items) {
      if (item.imageUrl.isEmpty) continue;
      _palette.show(item.imageUrl);
      break;
    }
    _colours = DetailPaletteFade(_palette, this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
    _colours.still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _colours.dispose();
    _palette.dispose();
    _entrance.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top = media.padding.top;
    final scaler = media.textScaler;
    final columns = (media.size.width / 200).floor().clamp(2, 5);
    final cardW = (media.size.width - _gutter * 2 - _gap * (columns - 1)) / columns;
    // Square art, then two caption lines as tall as the reader's text size.
    final cardH = cardW + 8 + scaler.scale(15) * 1.3 + 2 + scaler.scale(13) * 1.3 + 2;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: ArtworkWash.following(
                palette: _colours,
                tint: () => _colours.tint,
                washFraction: 0.2,
              ),
            ),
          ),
          CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(_gutter, top + 72, _gutter, 16),
                sliver: SliverToBoxAdapter(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.shelf.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppFont.style(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.7,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: _gutter),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: _gap,
                    mainAxisSpacing: 18,
                    mainAxisExtent: cardH,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _GridCard(
                      item: widget.shelf.items[i],
                      width: cardW,
                      artistNameHint: widget.artistNameHint,
                    ),
                    childCount: widget.shelf.items.length,
                    addAutomaticKeepAlives: false,
                  ),
                ),
              ),
              // Room for the mini player and nav bar.
              SliverToBoxAdapter(
                child: SizedBox(height: math.max(120.0, media.padding.bottom + 24)),
              ),
            ],
          ),
          _GridBar(
            scroll: _scroll,
            title: widget.shelf.title,
            colours: _colours,
            // As the large title leaves from under the bar.
            titleAppearsAt: scaler.scale(33) + 20,
          ),
        ],
      ),
    );
  }
}

/// The back button, and the title once the large one has scrolled away.
///
/// The pattern of `DetailTopBar`, without its capsule: this page has no actions.
class _GridBar extends StatelessWidget {
  const _GridBar({
    required this.scroll,
    required this.title,
    required this.colours,
    required this.titleAppearsAt,
  });

  final ScrollController scroll;
  final String title;
  final DetailPaletteFade colours;
  final double titleAppearsAt;

  double _fade(double from, double over) {
    if (!scroll.hasClients || !scroll.position.hasPixels) return 0;
    return ((scroll.offset - from) / over).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Stack(
        children: [
          // Cards scrolling under the bar are dimmed, with no edge to see.
          IgnorePointer(
            child: RepaintBoundary(
              child: ListenableBuilder(
                listenable: Listenable.merge([scroll, colours]),
                builder: (context, _) {
                  final ArtworkPalette pal = colours.value;
                  final scrim = _fade(0, 48);
                  return Container(
                    height: top + 92,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          for (final a in const [0.95, 0.90, 0.55, 0.0])
                            pal.wash.withValues(alpha: a * scrim),
                        ],
                        stops: const [0.0, 0.52, 0.74, 1.0],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12, top + 8, 12, 0),
            child: SizedBox(
              height: DetailGlass.barSize,
              child: Row(
                children: [
                  DetailGlassScope(
                    accent: Colors.white,
                    child: SizedBox.square(
                      dimension: DetailGlass.barSize,
                      child: DetailGlassCircle(
                        icon: Icons.arrow_back_rounded,
                        label: 'Back',
                        onTap: () => Navigator.maybePop(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: IgnorePointer(
                      child: ListenableBuilder(
                        listenable: scroll,
                        // Faded by its colour: nothing fades around glass.
                        builder: (context, _) {
                          final fade = _fade(titleAppearsAt, 40);
                          if (fade == 0) return const SizedBox.shrink();
                          return Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(
                              color: Colors.white.withValues(alpha: fade),
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GridCard extends StatelessWidget {
  const _GridCard({required this.item, required this.width, this.artistNameHint});

  final DetailShelfItem item;
  final double width;
  final String? artistNameHint;

  @override
  Widget build(BuildContext context) {
    void open() => openDetailShelfItem(context, item, artistNameHint: artistNameHint);
    return Semantics(
      button: true,
      label: item.subtitle.isEmpty ? item.title : '${item.title}, ${item.subtitle}',
      onTap: open,
      excludeSemantics: true,
      child: PressableScale(
        onTap: open,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: width,
                height: width,
                color: Colors.white.withValues(alpha: 0.08),
                child: item.imageUrl.isEmpty
                    ? const ArtPlaceholder(icon: Icons.album_rounded)
                    : CachedNetworkImage(
                        imageUrl: item.imageUrl,
                        // The shelf card's decode: the picture just tapped
                        // past is in the cache already.
                        memCacheWidth: AppImageCache.cardMemCache,
                        memCacheHeight: AppImageCache.cardMemCache,
                        fit: BoxFit.cover,
                        fadeInDuration: Motion.resolve(context, Motion.normal),
                        errorWidget: (_, __, ___) => const ArtPlaceholder(icon: Icons.album_rounded),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppFont.style(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppFont.style(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 13,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
