// lib/screens/settings/about_header.dart
//
// The app's mark and name, at the top of About.

import 'package:flutter/material.dart';

import '../../theme/app_font.dart';

class AboutHeader extends StatelessWidget {
  const AboutHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        children: [
          // The mark is drawn on black: rounded, it reads as the app's icon.
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Image.asset(
              'assets/images/app_logo.png',
              height: 88,
              width: 88,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded,
                  color: Colors.white38, size: 64),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Mine Music',
            textAlign: TextAlign.center,
            style: AppFont.style(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
            ),
          ),
        ],
      ),
    );
  }
}
