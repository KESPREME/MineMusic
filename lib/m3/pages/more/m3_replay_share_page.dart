// The picture before it is shared: see it, then hand it to the system, or send
// the words instead.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../presentation/replay/replay_share_card.dart';
import '../../../presentation/replay/without_mini_player.dart';
import '../../../presentation/share_card/share_card_renderer.dart';
import '../../../presentation/share_card/share_picture.dart';
import '../../../presentation/share_card/share_picture_view.dart';
import '../../../presentation/share_card/share_png.dart';
import '../../../screens/replay_screen.dart' show replayShareText;
import '../../../services/replay/replay_summary.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_connected_group.dart';
import '../../components/m3_loading_indicator.dart';
import '../../player/m3_mini_host.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import 'm3_route.dart';

Future<void> openM3ReplayShare(BuildContext context, ReplaySummary summary) {
  final motion = M3Motion.of(context);
  return withoutMiniPlayer(
    context,
    () => Navigator.of(context, rootNavigator: true).push<void>(
      M3AxisRoute<void>(
        motion: motion,
        builder: (_) => M3ReplaySharePage(summary: summary),
      ),
    ),
  );
}

class M3ReplaySharePage extends StatelessWidget {
  const M3ReplaySharePage({super.key, required this.summary, this.render});

  final ReplaySummary summary;

  /// Draws the picture; tests hand in their own.
  final Future<Uint8List> Function()? render;

  @override
  Widget build(BuildContext context) => M3SharePicturePage(
        SharePicture(
          name: 'replay',
          description: 'Picture of your ${summary.label} Replay',
          text: (_) => replayShareText(summary),
          render: (_) =>
              render?.call() ?? renderShareCard(replayShareCard(summary)),
        ),
      );
}

/// Any picture, seen before it is shared.
class M3SharePicturePage extends StatefulWidget {
  const M3SharePicturePage(this.picture, {super.key});

  final SharePicture picture;

  static Future<void> open(BuildContext context, SharePicture picture) =>
      Navigator.of(context, rootNavigator: true).push<void>(
        M3AxisRoute<void>(
          motion: M3Motion.of(context),
          builder: (_) => M3SharePicturePage(picture),
        ),
      );

  @override
  State<M3SharePicturePage> createState() => _M3SharePicturePageState();
}

class _M3SharePicturePageState extends State<M3SharePicturePage> {
  int _size = 1;

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final picture = widget.picture;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SharePictureView(
            version: _size,
            render: () => picture.render(_size),
            builder: (context, png, failed, retry) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text('Share',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type.emphasized.headlineSmall!
                                .copyWith(color: scheme.onSurface)),
                      ),
                    ),
                    M3IconButton(
                      icon: Icons.close_rounded,
                      semanticLabel: 'Close',
                      onPressed: () => Navigator.maybePop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: M3Motion.pictureIn * 2,
                      child: failed
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text("Couldn't make the picture.",
                                    textAlign: TextAlign.center,
                                    style: type.baseline.bodyLarge!
                                        .copyWith(color: scheme.onSurface)),
                                const SizedBox(height: 8),
                                M3Button(
                                  label: 'Try again',
                                  variant: M3ButtonVariant.text,
                                  onPressed: retry,
                                ),
                              ],
                            )
                          : png == null
                              ? const M3LoadingIndicator(
                                  semanticLabel: 'Making your picture')
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                      M3Corners.largeIncreased),
                                  child: Image.memory(
                                    png,
                                    fit: BoxFit.contain,
                                    gaplessPlayback: true,
                                    semanticLabel: picture.description,
                                  ),
                                ),
                    ),
                  ),
                ),
                if (picture.sizes > 1) ...[
                  const SizedBox(height: 12),
                  M3ConnectedGroup<int>(
                    height: 48,
                    segments: [
                      for (var i = 1; i <= picture.sizes; i++)
                        M3Segment(
                            value: i, label: i == 1 ? '1 line' : '$i lines'),
                    ],
                    selected: {_size},
                    onChanged: (v) => setState(() => _size = v.first),
                  ),
                ],
                const SizedBox(height: 16),
                M3Button(
                  label: 'Share picture',
                  icon: Icons.ios_share_rounded,
                  size: M3ButtonSize.medium,
                  onPressed: png == null
                      ? null
                      : () => sharePng(png, name: picture.name),
                ),
                const SizedBox(height: 4),
                M3Button(
                  label: 'Share as text',
                  variant: M3ButtonVariant.text,
                  onPressed: () => SharePlus.instance
                      .share(ShareParams(text: picture.text(_size))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
