import 'package:flutter/material.dart';

import '../../../widgets/moments/moment_card_body.dart';
import '../../../widgets/moments/moment_palette.dart';
import '../../../widgets/moments/moment_slot.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_press.dart';
import '../../motion/m3_spring_builder.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';

/// Home's moment card, as a sliver.
class M3MomentSliver extends StatelessWidget {
  const M3MomentSliver({super.key});

  @override
  Widget build(BuildContext context) => MomentSlot(
        card: (context, data) => M3MomentCard(data),
        fold: _fold,
      );

  static Widget _fold(BuildContext context, bool open, Widget card) =>
      M3SpringBuilder(
        target: open ? 1 : 0,
        child: card,
        builder: (context, shown, child) => !open && shown <= 0.001
            ? const SizedBox(width: double.infinity)
            : MomentFolded(
                shown: shown.clamp(0.0, 1.0), open: open, child: child!),
      );
}

class M3MomentCard extends StatelessWidget {
  const M3MomentCard(this.data, {super.key});

  final MomentCardData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final copy = data.copy;
    final act = data.busy ? null : data.onAct;
    final shape = BorderRadius.circular(M3Corners.extraLarge);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 0),
      child: Stack(
        children: [
          M3Press(
            onTap: act,
            semanticLabel: '${copy.title}. ${copy.action}',
            stateLayerShape: (_) =>
                RoundedRectangleBorder(borderRadius: shape),
            builder: (context, pressed, states) => DecoratedBox(
              decoration: BoxDecoration(
                // The surface with a little of the occasion's colour in it.
                color: Color.alphaBlend(MomentPalette.tint(data.moment.kind),
                    scheme.surfaceContainerHigh),
                borderRadius: shape,
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: MomentCardBody(
                  kind: data.moment.kind,
                  artRadius: M3Corners.largeIncreased,
                  title: MomentTitle(
                    copy.title,
                    style: type.emphasized.titleMedium!
                        .copyWith(height: 1.25, color: scheme.onSurface),
                  ),
                  button: _Pill(label: copy.action, busy: data.busy),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 0,
            child: M3IconButton(
              icon: Icons.close_rounded,
              semanticLabel: 'Dismiss',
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.secondaryContainer,
        shape: const StadiumBorder(),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 14, 4),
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
                            strokeWidth: 2,
                            color: scheme.onSecondaryContainer),
                      )
                    : Icon(Icons.play_arrow_rounded,
                        size: 18, color: scheme.onSecondaryContainer),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type.emphasized.labelLarge!
                      .copyWith(color: scheme.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
