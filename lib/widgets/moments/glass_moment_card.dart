// The moment card in Liquid Glass: painted glass, no backdrop read.

import 'package:flutter/material.dart';

import '../../design/glass/glass_surface.dart';
import '../../design/tokens/motion.dart';
import '../../design/tokens/space.dart';
import '../../design/tokens/type.dart' as type;
import '../../presentation/home/home_tokens.dart';
import '../home_sections.dart' show PressableScale;
import '../jelly_icon_button.dart';
import 'moment_card_body.dart';
import 'moment_palette.dart';
import 'moment_slot.dart';

/// Home's moment card, as a sliver.
class GlassMomentSliver extends StatelessWidget {
  const GlassMomentSliver({super.key});

  @override
  Widget build(BuildContext context) => MomentSlot(
        card: (context, data) => GlassMomentCard(data),
        fold: _fold,
      );

  static Widget _fold(BuildContext context, bool open, Widget card) =>
      TweenAnimationBuilder<double>(
        tween: Tween(end: open ? 1 : 0),
        duration: Motion.resolve(context, Motion.emphasized),
        curve: Motion.standard,
        child: card,
        builder: (context, shown, child) => !open && shown == 0
            ? const SizedBox(width: double.infinity)
            : MomentFolded(shown: shown, open: open, child: child!),
      );
}

class GlassMomentCard extends StatelessWidget {
  const GlassMomentCard(this.data, {super.key});

  final MomentCardData data;

  @override
  Widget build(BuildContext context) {
    final copy = data.copy;
    final act = data.busy ? null : data.onAct;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HomeTokens.contentPadding, Spacing.md,
          HomeTokens.contentPadding, 0),
      child: Stack(
        children: [
          Semantics(
            container: true,
            button: true,
            enabled: act != null,
            label: '${copy.title}. ${copy.action}',
            onTap: act,
            excludeSemantics: true,
            child: PressableScale(
              onTap: act,
              child: GlassSurface(
                borderRadius: Radii.large,
                // The occasion's colour, faint, over the glass.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: MomentPalette.tint(data.moment.kind),
                    borderRadius: BorderRadius.circular(Radii.large),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.sm),
                    child: MomentCardBody(
                      kind: data.moment.kind,
                      artRadius: Radii.medium,
                      title: MomentTitle(
                        copy.title,
                        style: type.Type.body(context).copyWith(
                            fontSize: 16,
                            height: 1.25,
                            fontWeight: FontWeight.w700),
                      ),
                      button: _Pill(label: copy.action, busy: data.busy),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: JellyIconButton(
              icon: const Icon(Icons.close_rounded),
              iconSize: 18,
              color: Colors.white.withValues(alpha: 0.6),
              tooltip: 'Dismiss',
              constraints:
                  const BoxConstraints.tightFor(width: 48, height: 48),
              onPressed: data.onDismiss,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.busy});

  final String label;
  final bool busy;

  /// Black or white, whichever reads on [ground]: one of the two is 4.5:1 or
  /// better on any accent.
  static Color _inkOn(Color ground) =>
      1.05 / (ground.computeLuminance() + .05) >= 4.5
          ? Colors.white
          : Colors.black;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = _inkOn(scheme.primary);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primary,
        shape: const StadiumBorder(),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 14, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: busy
                    ? Padding(
                        padding: const EdgeInsets.all(2),
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: ink),
                      )
                    : Icon(Icons.play_arrow_rounded, size: 18, color: ink),
              ),
              const SizedBox(width: Spacing.xs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type.Type.label(context).copyWith(color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
