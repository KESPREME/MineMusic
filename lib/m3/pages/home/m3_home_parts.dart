import 'package:flutter/material.dart';

import '../../components/m3_loading_indicator.dart';
import '../../tokens/m3_type.dart';
import '../../tokens/m3_corners.dart';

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
