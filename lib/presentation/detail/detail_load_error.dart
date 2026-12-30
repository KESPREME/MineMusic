import 'package:flutter/material.dart';

import '../../theme/app_font.dart';

/// Where the list of a detail page would be, when there is none to show.
class DetailLoadError extends StatelessWidget {
  const DetailLoadError({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.accent,
    required this.onRetry,
  });

  final IconData icon;
  final String title;
  final String message;
  final Color accent;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 140),
      child: Column(
        children: [
          Icon(icon, size: 44, color: Colors.white.withValues(alpha: 0.35)),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppFont.style(color: Colors.white.withValues(alpha: 0.85), fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppFont.style(color: Colors.white.withValues(alpha: 0.6), fontSize: 14),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text('Try again', style: AppFont.style(fontWeight: FontWeight.w700, fontSize: 14.5)),
            style: TextButton.styleFrom(foregroundColor: accent, minimumSize: const Size(48, 48)),
          ),
        ],
      ),
    );
  }
}
