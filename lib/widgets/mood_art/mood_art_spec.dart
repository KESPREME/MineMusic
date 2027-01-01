import 'package:flutter/material.dart';

/// Distinct original album-cover-style vector compositions.
enum MoodArtMotif {
  chill,
  focus,
  workout,
  party,
  romance,
  sad,
  sleep,
  commute,
  feelGood,
  gaming,
  pop,
  rock,
  hipHop,
  electronic,
  indie,
  rnb,
  latin,
  kpop,
  jazz,
  classical,
  hindi,
  punjabi,
  metal,
  folk,
  blues,
  reggae,
  country,
}

/// Curated palette for one cover in either dark or light mode.
class MoodArtPalette {
  const MoodArtPalette({
    required this.baseStart,
    required this.baseEnd,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.scrim,
    required this.ink,
  });

  final Color baseStart;
  final Color baseEnd;
  final Color primary;
  final Color secondary;
  final Color accent;

  /// Protective gradient color behind the typography zone.
  final Color scrim;

  /// Foreground text color (guaranteed >= 4.5:1 over every pixel of the
  /// label zone at every animation phase).
  final Color ink;
}

/// Full visual specification for one mood or genre card.
class MoodArtSpec {
  const MoodArtSpec({
    required this.motif,
    required this.dark,
    required this.light,
    required this.seed,
  });

  final MoodArtMotif motif;
  final MoodArtPalette dark;
  final MoodArtPalette light;

  /// Deterministic phase offset in [0, 1) so adjacent cards drift organically.
  final double seed;

  MoodArtPalette paletteFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// Maps any mood or genre title to a designed album-cover composition and
/// theme-aware accessible palette.
abstract final class MoodArtCatalog {
  static const Color _darkInk = Color(0xFFFFFFFF);
  static const Color _lightInk = Color(0xFF10131A);

  /// Every canonical composition, used by tests to verify contrast across all
  /// motifs in both dark and light modes.
  static const Map<MoodArtMotif, MoodArtSpec> specs = {
    MoodArtMotif.chill: MoodArtSpec(
      motif: MoodArtMotif.chill,
      seed: 0.04,
      dark: MoodArtPalette(
        baseStart: Color(0xFF0E2A36),
        baseEnd: Color(0xFF091B24),
        primary: Color(0xFF4FB3C8),
        secondary: Color(0xFF286C82),
        accent: Color(0xFF9BE3EE),
        scrim: Color(0xFF07161E),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD9EFF4),
        baseEnd: Color(0xFFC5E4EC),
        primary: Color(0xFF1B7B93),
        secondary: Color(0xFF4EA8BE),
        accent: Color(0xFF0E5468),
        scrim: Color(0xFFDFF2F6),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.focus: MoodArtSpec(
      motif: MoodArtMotif.focus,
      seed: 0.11,
      dark: MoodArtPalette(
        baseStart: Color(0xFF161D3A),
        baseEnd: Color(0xFF0C1126),
        primary: Color(0xFF6B84E8),
        secondary: Color(0xFF33438A),
        accent: Color(0xFFB3C3FF),
        scrim: Color(0xFF0A0E20),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFDEE4F8),
        baseEnd: Color(0xFFCCD5F3),
        primary: Color(0xFF374FB5),
        secondary: Color(0xFF687ED6),
        accent: Color(0xFF1E2F7A),
        scrim: Color(0xFFE3E8FA),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.workout: MoodArtSpec(
      motif: MoodArtMotif.workout,
      seed: 0.19,
      dark: MoodArtPalette(
        baseStart: Color(0xFF3A1214),
        baseEnd: Color(0xFF1E080A),
        primary: Color(0xFFEF5350),
        secondary: Color(0xFF9B2226),
        accent: Color(0xFFFFB74D),
        scrim: Color(0xFF1A0708),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFADDD8),
        baseEnd: Color(0xFFF4C8C1),
        primary: Color(0xFFC62828),
        secondary: Color(0xFFE86A50),
        accent: Color(0xFF8E1616),
        scrim: Color(0xFFFBE3DF),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.party: MoodArtSpec(
      motif: MoodArtMotif.party,
      seed: 0.27,
      dark: MoodArtPalette(
        baseStart: Color(0xFF2D113D),
        baseEnd: Color(0xFF170822),
        primary: Color(0xFFD946EF),
        secondary: Color(0xFF7E22CE),
        accent: Color(0xFFFDE047),
        scrim: Color(0xFF14071E),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF2DCF8),
        baseEnd: Color(0xFFE6C6F2),
        primary: Color(0xFF9C27B0),
        secondary: Color(0xFFD05CE3),
        accent: Color(0xFF6A1B9A),
        scrim: Color(0xFFF5E3FA),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.romance: MoodArtSpec(
      motif: MoodArtMotif.romance,
      seed: 0.33,
      dark: MoodArtPalette(
        baseStart: Color(0xFF3B1325),
        baseEnd: Color(0xFF1E0812),
        primary: Color(0xFFF06292),
        secondary: Color(0xFF9C2755),
        accent: Color(0xFFFFB2C9),
        scrim: Color(0xFF1A0710),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFBDCE6),
        baseEnd: Color(0xFFF5C6D6),
        primary: Color(0xFFC2185B),
        secondary: Color(0xFFE96A97),
        accent: Color(0xFF880E4F),
        scrim: Color(0xFFFCE2EB),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.sad: MoodArtSpec(
      motif: MoodArtMotif.sad,
      seed: 0.41,
      dark: MoodArtPalette(
        baseStart: Color(0xFF1A2230),
        baseEnd: Color(0xFF0E131C),
        primary: Color(0xFF6482A8),
        secondary: Color(0xFF334763),
        accent: Color(0xFFA7C1DF),
        scrim: Color(0xFF0B1018),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFDFE6F0),
        baseEnd: Color(0xFFCDD8E6),
        primary: Color(0xFF3B5A80),
        secondary: Color(0xFF6C89AE),
        accent: Color(0xFF233A57),
        scrim: Color(0xFFE4EAF2),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.sleep: MoodArtSpec(
      motif: MoodArtMotif.sleep,
      seed: 0.48,
      dark: MoodArtPalette(
        baseStart: Color(0xFF141533),
        baseEnd: Color(0xFF0A0B1E),
        primary: Color(0xFF818CF8),
        secondary: Color(0xFF373B8C),
        accent: Color(0xFFE0E7FF),
        scrim: Color(0xFF08091A),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFE1E2F8),
        baseEnd: Color(0xFFD0D2F2),
        primary: Color(0xFF4338CA),
        secondary: Color(0xFF7B7FE0),
        accent: Color(0xFF2B248A),
        scrim: Color(0xFFE6E7FA),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.commute: MoodArtSpec(
      motif: MoodArtMotif.commute,
      seed: 0.54,
      dark: MoodArtPalette(
        baseStart: Color(0xFF332010),
        baseEnd: Color(0xFF1B1007),
        primary: Color(0xFFF59E0B),
        secondary: Color(0xFF9A5410),
        accent: Color(0xFFFDE68A),
        scrim: Color(0xFF170D06),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF9E9CF),
        baseEnd: Color(0xFFF2D9B3),
        primary: Color(0xFFB45309),
        secondary: Color(0xFFE08E2B),
        accent: Color(0xFF78350F),
        scrim: Color(0xFFFBEDD6),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.feelGood: MoodArtSpec(
      motif: MoodArtMotif.feelGood,
      seed: 0.61,
      dark: MoodArtPalette(
        baseStart: Color(0xFF382408),
        baseEnd: Color(0xFF1F1304),
        primary: Color(0xFFFBBF24),
        secondary: Color(0xFFB4690E),
        accent: Color(0xFFFEF08A),
        scrim: Color(0xFF1A1003),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFCF0CA),
        baseEnd: Color(0xFFF7E2A6),
        primary: Color(0xFFD97706),
        secondary: Color(0xFFF2A922),
        accent: Color(0xFF92400E),
        scrim: Color(0xFFFDF3D2),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.gaming: MoodArtSpec(
      motif: MoodArtMotif.gaming,
      seed: 0.67,
      dark: MoodArtPalette(
        baseStart: Color(0xFF0A2A22),
        baseEnd: Color(0xFF051814),
        primary: Color(0xFF10B981),
        secondary: Color(0xFF047857),
        accent: Color(0xFF6EE7B7),
        scrim: Color(0xFF041410),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD3F2E7),
        baseEnd: Color(0xFFBCE8D8),
        primary: Color(0xFF047857),
        secondary: Color(0xFF28A77E),
        accent: Color(0xFF064E3B),
        scrim: Color(0xFFDAF4EB),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.pop: MoodArtSpec(
      motif: MoodArtMotif.pop,
      seed: 0.72,
      dark: MoodArtPalette(
        baseStart: Color(0xFF3E102C),
        baseEnd: Color(0xFF210817),
        primary: Color(0xFFFF4D8D),
        secondary: Color(0xFFA8205A),
        accent: Color(0xFFFFB8D2),
        scrim: Color(0xFF1C0613),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFCD9E8),
        baseEnd: Color(0xFFF7C1D8),
        primary: Color(0xFFD81B60),
        secondary: Color(0xFFF06292),
        accent: Color(0xFF880E4F),
        scrim: Color(0xFFFDE0EC),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.rock: MoodArtSpec(
      motif: MoodArtMotif.rock,
      seed: 0.78,
      dark: MoodArtPalette(
        baseStart: Color(0xFF2B1316),
        baseEnd: Color(0xFF15090B),
        primary: Color(0xFFE11D48),
        secondary: Color(0xFF881337),
        accent: Color(0xFFFDA4AF),
        scrim: Color(0xFF13080A),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF7DADF),
        baseEnd: Color(0xFFEDC4CC),
        primary: Color(0xFFBE123C),
        secondary: Color(0xFFE35271),
        accent: Color(0xFF7A0D28),
        scrim: Color(0xFFF9E0E5),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.hipHop: MoodArtSpec(
      motif: MoodArtMotif.hipHop,
      seed: 0.84,
      dark: MoodArtPalette(
        baseStart: Color(0xFF261F14),
        baseEnd: Color(0xFF14100A),
        primary: Color(0xFFD4A037),
        secondary: Color(0xFF7B5B1B),
        accent: Color(0xFFF5D98E),
        scrim: Color(0xFF110D08),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF4EAD2),
        baseEnd: Color(0xFFE9DBB8),
        primary: Color(0xFF9A6B13),
        secondary: Color(0xFFC99B3B),
        accent: Color(0xFF5E3F08),
        scrim: Color(0xFFF7EEDB),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.electronic: MoodArtSpec(
      motif: MoodArtMotif.electronic,
      seed: 0.91,
      dark: MoodArtPalette(
        baseStart: Color(0xFF0A2436),
        baseEnd: Color(0xFF04131E),
        primary: Color(0xFF06B6D4),
        secondary: Color(0xFF0E7490),
        accent: Color(0xFF67E8F9),
        scrim: Color(0xFF03101A),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD2F0F7),
        baseEnd: Color(0xFFBAE5F0),
        primary: Color(0xFF0E7490),
        secondary: Color(0xFF22A6C4),
        accent: Color(0xFF0A4D61),
        scrim: Color(0xFFDAF3F9),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.indie: MoodArtSpec(
      motif: MoodArtMotif.indie,
      seed: 0.08,
      dark: MoodArtPalette(
        baseStart: Color(0xFF1C2B1E),
        baseEnd: Color(0xFF0E1710),
        primary: Color(0xFF84B86E),
        secondary: Color(0xFFC46D4E),
        accent: Color(0xFFD7E8B6),
        scrim: Color(0xFF0C140D),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFE3EEDB),
        baseEnd: Color(0xFFD3E3C7),
        primary: Color(0xFF477A37),
        secondary: Color(0xFFB85A3A),
        accent: Color(0xFF2A4F20),
        scrim: Color(0xFFE9F2E2),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.rnb: MoodArtSpec(
      motif: MoodArtMotif.rnb,
      seed: 0.16,
      dark: MoodArtPalette(
        baseStart: Color(0xFF2C1733),
        baseEnd: Color(0xFF160B1B),
        primary: Color(0xFFC084FC),
        secondary: Color(0xFF7E4699),
        accent: Color(0xFFF3D5C0),
        scrim: Color(0xFF130917),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFEEE0F6),
        baseEnd: Color(0xFFE2CCEE),
        primary: Color(0xFF7B3FA0),
        secondary: Color(0xFFB47AD6),
        accent: Color(0xFF4F226C),
        scrim: Color(0xFFF2E6F8),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.latin: MoodArtSpec(
      motif: MoodArtMotif.latin,
      seed: 0.23,
      dark: MoodArtPalette(
        baseStart: Color(0xFF3C1B10),
        baseEnd: Color(0xFF200D07),
        primary: Color(0xFFF97316),
        secondary: Color(0xFFDC2626),
        accent: Color(0xFFFDE047),
        scrim: Color(0xFF1C0B06),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFBE1D1),
        baseEnd: Color(0xFFF5CDB6),
        primary: Color(0xFFC2410C),
        secondary: Color(0xFFE66B2C),
        accent: Color(0xFF8C2806),
        scrim: Color(0xFFFCE7DA),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.kpop: MoodArtSpec(
      motif: MoodArtMotif.kpop,
      seed: 0.31,
      dark: MoodArtPalette(
        baseStart: Color(0xFF24143B),
        baseEnd: Color(0xFF120A21),
        primary: Color(0xFFA78BFA),
        secondary: Color(0xFFEC4899),
        accent: Color(0xFFFBCFE8),
        scrim: Color(0xFF0F081C),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFEAE1FB),
        baseEnd: Color(0xFFDDCDF7),
        primary: Color(0xFF6D28D9),
        secondary: Color(0xFFDB2777),
        accent: Color(0xFF4C1D95),
        scrim: Color(0xFFEFE7FC),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.jazz: MoodArtSpec(
      motif: MoodArtMotif.jazz,
      seed: 0.39,
      dark: MoodArtPalette(
        baseStart: Color(0xFF102038),
        baseEnd: Color(0xFF081120),
        primary: Color(0xFFE09F3E),
        secondary: Color(0xFF2D5587),
        accent: Color(0xFFF4D399),
        scrim: Color(0xFF070F1C),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFDCE7F6),
        baseEnd: Color(0xFFC9DAEE),
        primary: Color(0xFF1D4E89),
        secondary: Color(0xFFC6801C),
        accent: Color(0xFF112F57),
        scrim: Color(0xFFE3ECF8),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.classical: MoodArtSpec(
      motif: MoodArtMotif.classical,
      seed: 0.46,
      dark: MoodArtPalette(
        baseStart: Color(0xFF282019),
        baseEnd: Color(0xFF15100C),
        primary: Color(0xFFD6B588),
        secondary: Color(0xFF7D6245),
        accent: Color(0xFFF3E2C7),
        scrim: Color(0xFF120E0A),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF2EAE0),
        baseEnd: Color(0xFFE6DACB),
        primary: Color(0xFF7A5634),
        secondary: Color(0xFFB38D63),
        accent: Color(0xFF4D341C),
        scrim: Color(0xFFF5EFE7),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.hindi: MoodArtSpec(
      motif: MoodArtMotif.hindi,
      seed: 0.53,
      dark: MoodArtPalette(
        baseStart: Color(0xFF3A1612),
        baseEnd: Color(0xFF1E0A08),
        primary: Color(0xFFF59E0B),
        secondary: Color(0xFFBE342A),
        accent: Color(0xFFFDE68A),
        scrim: Color(0xFF1A0806),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFFAE4D2),
        baseEnd: Color(0xFFF3D1B8),
        primary: Color(0xFFB8321F),
        secondary: Color(0xFFD9820B),
        accent: Color(0xFF7A1E11),
        scrim: Color(0xFFFCE9DA),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.punjabi: MoodArtSpec(
      motif: MoodArtMotif.punjabi,
      seed: 0.62,
      dark: MoodArtPalette(
        baseStart: Color(0xFF0E2A33),
        baseEnd: Color(0xFF07171D),
        primary: Color(0xFFF59E0B),
        secondary: Color(0xFF14B8A6),
        accent: Color(0xFFFDE047),
        scrim: Color(0xFF061318),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD6F0EE),
        baseEnd: Color(0xFFC0E5E2),
        primary: Color(0xFF0F766E),
        secondary: Color(0xFFD97706),
        accent: Color(0xFF0B4F4A),
        scrim: Color(0xFFDEF3F1),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.metal: MoodArtSpec(
      motif: MoodArtMotif.metal,
      seed: 0.70,
      dark: MoodArtPalette(
        baseStart: Color(0xFF1E2229),
        baseEnd: Color(0xFF0E1014),
        primary: Color(0xFF94A3B8),
        secondary: Color(0xFFDC2626),
        accent: Color(0xFFE2E8F0),
        scrim: Color(0xFF0C0E12),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFE2E6EC),
        baseEnd: Color(0xFFD0D7E0),
        primary: Color(0xFF334155),
        secondary: Color(0xFFB91C1C),
        accent: Color(0xFF1E293B),
        scrim: Color(0xFFE7EBF0),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.folk: MoodArtSpec(
      motif: MoodArtMotif.folk,
      seed: 0.77,
      dark: MoodArtPalette(
        baseStart: Color(0xFF162B20),
        baseEnd: Color(0xFF0B1711),
        primary: Color(0xFF52B788),
        secondary: Color(0xFFD4A373),
        accent: Color(0xFFB7E4C7),
        scrim: Color(0xFF09140E),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD9EFE2),
        baseEnd: Color(0xFFC5E4D2),
        primary: Color(0xFF2D6A4F),
        secondary: Color(0xFF9C6644),
        accent: Color(0xFF1B4332),
        scrim: Color(0xFFE0F3E8),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.blues: MoodArtSpec(
      motif: MoodArtMotif.blues,
      seed: 0.85,
      dark: MoodArtPalette(
        baseStart: Color(0xFF111F3D),
        baseEnd: Color(0xFF081022),
        primary: Color(0xFF3B82F6),
        secondary: Color(0xFF1D4ED8),
        accent: Color(0xFF93C5FD),
        scrim: Color(0xFF060D1C),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD9E6FC),
        baseEnd: Color(0xFFC4D8F8),
        primary: Color(0xFF1D4ED8),
        secondary: Color(0xFF4F83F1),
        accent: Color(0xFF1E3A8A),
        scrim: Color(0xFFE0EBFC),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.reggae: MoodArtSpec(
      motif: MoodArtMotif.reggae,
      seed: 0.92,
      dark: MoodArtPalette(
        baseStart: Color(0xFF132A18),
        baseEnd: Color(0xFF09160C),
        primary: Color(0xFF22C55E),
        secondary: Color(0xFFEAB308),
        accent: Color(0xFFEF4444),
        scrim: Color(0xFF08130A),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFD9F2DF),
        baseEnd: Color(0xFFC5E8CE),
        primary: Color(0xFF15803D),
        secondary: Color(0xFFCA8A04),
        accent: Color(0xFFB91C1C),
        scrim: Color(0xFFE0F5E5),
        ink: _lightInk,
      ),
    ),
    MoodArtMotif.country: MoodArtSpec(
      motif: MoodArtMotif.country,
      seed: 0.96,
      dark: MoodArtPalette(
        baseStart: Color(0xFF331F14),
        baseEnd: Color(0xFF1B0F09),
        primary: Color(0xFFD97742),
        secondary: Color(0xFF8C4A27),
        accent: Color(0xFFF3C59F),
        scrim: Color(0xFF170D08),
        ink: _darkInk,
      ),
      light: MoodArtPalette(
        baseStart: Color(0xFFF5E3D5),
        baseEnd: Color(0xFFEBD1BE),
        primary: Color(0xFF9A461C),
        secondary: Color(0xFFCC7847),
        accent: Color(0xFF6B2F10),
        scrim: Color(0xFFF8E9DD),
        ink: _lightInk,
      ),
    ),
  };

  static const List<MoodArtMotif> _fallbackOrder = [
    MoodArtMotif.chill,
    MoodArtMotif.indie,
    MoodArtMotif.jazz,
    MoodArtMotif.electronic,
    MoodArtMotif.rnb,
    MoodArtMotif.latin,
    MoodArtMotif.feelGood,
    MoodArtMotif.folk,
    MoodArtMotif.pop,
    MoodArtMotif.commute,
    MoodArtMotif.blues,
    MoodArtMotif.kpop,
  ];

  /// Resolve any mood or genre label into its designed cover specification.
  static MoodArtSpec resolve(String label) {
    final s = label.toLowerCase().trim();
    final motif = _matchMotif(s) ?? _fallbackFor(s);
    final base = specs[motif]!;
    // Slight deterministic phase nudge for distinct labels sharing a family.
    final hash = _stableHash(s);
    final seed = (base.seed + (hash % 17) * 0.013) % 1.0;
    return MoodArtSpec(
      motif: base.motif,
      dark: base.dark,
      light: base.light,
      seed: seed,
    );
  }

  static MoodArtMotif? _matchMotif(String s) {
    if (s.contains('chill') ||
        s.contains('relax') ||
        s.contains('lo-fi') ||
        s.contains('lofi') ||
        s.contains('ambient') ||
        s.contains('unwind')) {
      return MoodArtMotif.chill;
    }
    if (s.contains('focus') || s.contains('study') || s.contains('concentrat')) {
      return MoodArtMotif.focus;
    }
    if (s.contains('workout') ||
        s.contains('energ') ||
        s.contains('fitness') ||
        s.contains('gym') ||
        s.contains('pump') ||
        s.contains('running')) {
      return MoodArtMotif.workout;
    }
    if (s.contains('party') || s.contains('club') || s.contains('celebrat')) {
      return MoodArtMotif.party;
    }
    if (s.contains('romanc') || s.contains('romantic') || s.contains('love')) {
      return MoodArtMotif.romance;
    }
    if (s.contains('sad') ||
        s.contains('heartbreak') ||
        s.contains('melanchol')) {
      return MoodArtMotif.sad;
    }
    if (s.contains('sleep') ||
        s.contains('calm') ||
        s.contains('bedtime') ||
        s.contains('meditat') ||
        s.contains('lullaby')) {
      return MoodArtMotif.sleep;
    }
    if (s.contains('commute') ||
        s.contains('drive') ||
        s.contains('road') ||
        s.contains('travel')) {
      return MoodArtMotif.commute;
    }
    if (s.contains('feel good') ||
        s.contains('feel-good') ||
        s.contains('happy') ||
        s.contains('positive') ||
        s.contains('good vibe') ||
        s.contains('sunshine') ||
        s.contains('summer') ||
        s.contains('upbeat')) {
      return MoodArtMotif.feelGood;
    }
    if (s.contains('gaming') || s.contains('game') || s.contains('esport')) {
      return MoodArtMotif.gaming;
    }
    if (s.contains('k-pop') || s.contains('kpop') || s.contains('korean')) {
      return MoodArtMotif.kpop;
    }
    if (s.contains('hip-hop') ||
        s.contains('hip hop') ||
        s.contains('hiphop') ||
        s.contains('rap') ||
        s.contains('trap') ||
        s.contains('drill')) {
      return MoodArtMotif.hipHop;
    }
    if (s.contains('electronic') ||
        s.contains('edm') ||
        s.contains('dance') ||
        s.contains('house') ||
        s.contains('techno') ||
        s.contains('trance') ||
        s.contains('dubstep')) {
      return MoodArtMotif.electronic;
    }
    if (s.contains('r&b') ||
        s.contains('rnb') ||
        s.contains('soul') ||
        s.contains('funk') ||
        s.contains('motown')) {
      return MoodArtMotif.rnb;
    }
    if (s.contains('punjabi') ||
        s.contains('bhangra') ||
        s.contains('haryanvi') ||
        s.contains('bhojpuri')) {
      return MoodArtMotif.punjabi;
    }
    if (s.contains('hindi') ||
        s.contains('bollywood') ||
        s.contains('filmi') ||
        s.contains('ghazal') ||
        s.contains('sufi') ||
        s.contains('devotional') ||
        s.contains('indian') ||
        s.contains('desi') ||
        s.contains('tamil') ||
        s.contains('telugu') ||
        s.contains('bengali')) {
      return MoodArtMotif.hindi;
    }
    if (s.contains('classical') ||
        s.contains('carnatic') ||
        s.contains('hindustani') ||
        s.contains('orchestr') ||
        s.contains('piano') ||
        s.contains('opera') ||
        s.contains('instrumental')) {
      return MoodArtMotif.classical;
    }
    if (s.contains('jazz') || s.contains('swing') || s.contains('bebop')) {
      return MoodArtMotif.jazz;
    }
    if (s.contains('metal') || s.contains('hardcore')) {
      return MoodArtMotif.metal;
    }
    if (s.contains('rock') || s.contains('punk') || s.contains('grunge')) {
      return MoodArtMotif.rock;
    }
    if (s.contains('indie') || s.contains('alternative') || s.contains('alt ')) {
      return MoodArtMotif.indie;
    }
    if (s.contains('latin') ||
        s.contains('reggaeton') ||
        s.contains('salsa') ||
        s.contains('brazil') ||
        s.contains('samba') ||
        s.contains('arabic')) {
      return MoodArtMotif.latin;
    }
    if (s.contains('folk') ||
        s.contains('acoustic') ||
        s.contains('singer') ||
        s.contains('unplugged')) {
      return MoodArtMotif.folk;
    }
    if (s.contains('blues')) return MoodArtMotif.blues;
    if (s.contains('reggae') ||
        s.contains('african') ||
        s.contains('afrobeat') ||
        s.contains('caribbean')) {
      return MoodArtMotif.reggae;
    }
    if (s.contains('country') ||
        s.contains('americana') ||
        s.contains('bluegrass')) {
      return MoodArtMotif.country;
    }
    if (s.contains('pop') || s.contains('decade') || s.contains('90s') || s.contains('2000s')) {
      return MoodArtMotif.pop;
    }
    return null;
  }

  static MoodArtMotif _fallbackFor(String s) =>
      _fallbackOrder[_stableHash(s) % _fallbackOrder.length];

  static int _stableHash(String s) {
    var h = 2166136261;
    for (final unit in s.codeUnits) {
      h ^= unit;
      h = (h * 16777619) & 0x7fffffff;
    }
    return h;
  }
}
