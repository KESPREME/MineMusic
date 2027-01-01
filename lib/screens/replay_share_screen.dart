// The picture before it is shared: see it, then hand it to the system, or send
// the words instead.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../design/tokens/motion.dart';
import '../presentation/replay/replay_share_card.dart';
import '../presentation/replay/without_mini_player.dart';
import '../presentation/share_card/share_card_renderer.dart';
import '../presentation/share_card/share_picture_view.dart';
import '../presentation/share_card/share_png.dart';
import '../services/replay/replay_summary.dart';
import '../widgets/jelly_icon_button.dart';
import '../widgets/replay/replay_card.dart';
import 'replay_screen.dart' show replayShareText;

class ReplayShareScreen extends StatelessWidget {
  const ReplayShareScreen({super.key, required this.summary, this.render});

  final ReplaySummary summary;

  /// Draws the picture; tests hand in their own.
  final Future<Uint8List> Function()? render;

  static Future<void> open(BuildContext context, ReplaySummary summary) =>
      withoutMiniPlayer(
        context,
        () => Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(
              builder: (_) => ReplayShareScreen(summary: summary)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [ReplayStyle.canvasTop, ReplayStyle.canvasBottom],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
            child: SharePictureView(
              render: render ?? () => renderShareCard(replayShareCard(summary)),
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
                              style: ReplayStyle.title(24)),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'Close',
                        child: JellyIconButton(
                          onPressed: () => Navigator.maybePop(context),
                          icon: const Icon(Icons.close_rounded,
                              color: Colors.white, size: 28),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: Motion.resolve(context, Motion.emphasized),
                        child: failed
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text("Couldn't make the picture.",
                                      textAlign: TextAlign.center,
                                      style: ReplayStyle.meta(
                                          size: 16, alpha: 0.75)),
                                  TextButton(
                                      onPressed: retry,
                                      child: const Text('Try again')),
                                ],
                              )
                            : png == null
                                ? const CircularProgressIndicator(
                                    color: Colors.white,
                                    semanticsLabel: 'Making your picture',
                                  )
                                : ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: Image.memory(
                                      png,
                                      fit: BoxFit.contain,
                                      semanticLabel:
                                          'Picture of your ${summary.label} Replay',
                                    ),
                                  ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor:
                          Colors.white.withValues(alpha: 0.2),
                      minimumSize: const Size.fromHeight(54),
                    ),
                    onPressed: png == null
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            sharePng(png, name: 'replay');
                          },
                    icon: const Icon(Icons.ios_share_rounded),
                    // No colour of its own: the button's, on or off.
                    label: const Text('Share picture',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48)),
                    onPressed: () => SharePlus.instance
                        .share(ShareParams(text: replayShareText(summary))),
                    child: Text('Share as text',
                        style: ReplayStyle.title(15, weight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
