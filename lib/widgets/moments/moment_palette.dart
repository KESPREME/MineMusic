// The festival colours, in one place. They colour the card's drawing, which has
// a ground of its own and so reads the same in light and dark, and a faint tint
// of the card it lies on.

import 'dart:ui';

import '../../services/moments/moment.dart';

abstract final class MomentPalette {
  static const Color white = Color(0xFFFFFFFF);

  /// How much of the occasion's colour the card's surface takes.
  static const double tintAlpha = .08;

  /// The occasion's colour, as faint as the card wears it.
  static Color tint(MomentKind kind) => switch (kind) {
        MomentKind.diwali => flameBase,
        MomentKind.holi => gulalPink,
        MomentKind.newYear => gold,
        MomentKind.christmas => flagGreen,
        MomentKind.valentines => carnation,
        MomentKind.worldMusicDay => mint,
        MomentKind.independenceDay => saffron,
        MomentKind.republicDay => sky,
        MomentKind.yearInReview => lilac,
      }
          .withValues(alpha: tintAlpha);

  // Diwali: night, terracotta, flame.
  static const Color diwaliSky = Color(0xFF2B1648);
  static const Color diwaliNight = Color(0xFF10081E);
  static const Color clayLight = Color(0xFFD9774A);
  static const Color clayDark = Color(0xFF6E2A1C);
  static const Color brass = Color(0xFFF3BE63);
  static const Color oil = Color(0xFF3A160E);
  static const Color flameBase = Color(0xFFFF7A1A);
  static const Color flameMid = Color(0xFFFFC247);
  static const Color flameCore = Color(0xFFFFF6D5);

  // Holi: powder on paper.
  static const Color holiPaper = Color(0xFFFFF7EE);
  static const Color holiPaperEdge = Color(0xFFF6E6D6);
  static const Color gulalPink = Color(0xFFE8246F);
  static const Color gulalYellow = Color(0xFFFFB000);
  static const Color gulalTeal = Color(0xFF00A5B5);
  static const Color gulalGreen = Color(0xFF53B53C);
  static const Color gulalViolet = Color(0xFF7540D6);

  // New Year: midnight and gold.
  static const Color midnightTop = Color(0xFF17265A);
  static const Color midnight = Color(0xFF070B1D);
  static const Color goldLight = Color(0xFFFFE3A1);
  static const Color gold = Color(0xFFE9B54C);
  static const Color goldDeep = Color(0xFF8E6321);
  static const Color rose = Color(0xFFFF8FA8);
  static const Color ice = Color(0xFF9FD8FF);

  // Valentine's Day: wine and rose.
  static const Color wine = Color(0xFF57122F);
  static const Color wineDeep = Color(0xFF22050F);
  static const Color blush = Color(0xFFFFC9D4);
  static const Color carnation = Color(0xFFFF5C86);

  // Christmas: fir, lamps.
  static const Color firTop = Color(0xFF12483A);
  static const Color fir = Color(0xFF061C16);
  static const Color wire = Color(0xFF6E8F80);
  static const Color socket = Color(0xFFBFA46A);
  static const Color lampRed = Color(0xFFFF5157);
  static const Color lampGold = Color(0xFFFFC44D);
  static const Color lampTeal = Color(0xFF45D6C4);
  static const Color lampWarm = Color(0xFFFFF0C9);

  // India's tricolour, top to bottom: saffron, white, green.
  static const Color saffron = Color(0xFFFF9933);
  static const Color flagWhite = Color(0xFFFFFFFF);
  static const Color flagGreen = Color(0xFF138808);
  static const Color navyTop = Color(0xFF16305A);
  static const Color navy = Color(0xFF07142C);
  static const Color skyTop = Color(0xFF0E2A57);
  static const Color skyLow = Color(0xFF3E6FA8);
  static const Color shade = Color(0xFF000000);

  // World Music Day: a wave of many voices.
  static const Color deepSea = Color(0xFF0F3144);
  static const Color deepViolet = Color(0xFF1C123C);
  static const Color coral = Color(0xFFFF7868);
  static const Color amber = Color(0xFFFFBE55);
  static const Color mint = Color(0xFF55E3BB);
  static const Color sky = Color(0xFF58B4FF);
  static const Color lilac = Color(0xFFB294FF);

  // The year in review.
  static const Color yearTop = Color(0xFF241A4A);
  static const Color yearLow = Color(0xFF0C0A1C);
}
