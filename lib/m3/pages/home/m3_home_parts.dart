import 'package:flutter/material.dart';

import '../../components/m3_loading_indicator.dart';
import '../../motion/m3_spring.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../../tokens/m3_corners.dart';

/// Fades in once as it arrives, by opacity alone.
class M3FadeIn extends StatefulWidget {
  const M3FadeIn({super.key, required this.child}) : sliver = false;

  const M3FadeIn.sliver({super.key, required this.child}) : sliver = true;

  final Widget child;
  final bool sliver;

  @override
  State<M3FadeIn> createState() => _M3FadeInState();
}

class _M3FadeInState extends State<M3FadeIn>
    with SingleTickerProviderStateMixin {
  M3Spring? _in;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = M3Motion.of(context);
    if (_in == null) {
      _in = M3Spring(vsync: this, value: motion.reduced ? 1 : 0);
      if (!motion.reduced) _in!.animateTo(1, motion.effectsDefault);
    } else if (motion.reduced) {
      _in!.jumpTo(1);
    }
  }

  @override
  void dispose() {
    _in?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: _in!,
        child: widget.child,
        builder: (context, v, child) => widget.sliver
            ? SliverOpacity(opacity: v.clamp(0.0, 1.0), sliver: child)
            : Opacity(opacity: v.clamp(0.0, 1.0), child: child),
      );
}

/// The wait for a page with nothing to show yet.
class M3Wait extends StatelessWidget {
  const M3Wait({super.key});

  @override
  Widget build(BuildContext context) => const SliverFillRemaining(
        hasScrollBody: false,
        child: M3LoadingGate(loading: true, child: SizedBox.shrink()),
      );
}

/// A quiet card with a line or two and one button, such as sign in.
class M3NoticeCard extends StatelessWidget {
  const M3NoticeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(M3Corners.extraLarge),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: type.emphasized.titleMedium!
                                .copyWith(color: scheme.onSurface)),
                        Text(message,
                            style: type.baseline.bodyMedium!
                                .copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(alignment: AlignmentDirectional.centerEnd, child: action),
            ],
          ),
        ),
      ),
    );
  }
}
