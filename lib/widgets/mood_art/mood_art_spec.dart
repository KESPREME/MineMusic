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

/// Bold, record-sleeve palette: saturated mid-tone ground, 3-4 flat graphic
/// colours with clear light/shadow contrast, and a deep localized corner shade
/// strictly behind the lower-left label.
class MoodArtPalette {
  const MoodArtPalette({
    required this.ground,
    required this.groundShadow,
    required this.primary,
    required this.secondary,
    required this.highlight,
    required this.shadow,
    required this.scrim,
    this.ink = const Color(0xFFFFFFFF),
  });

  /// Confident saturated main sleeve ground.
  final Color ground;

  /// Deeper shade of the sleeve ground for angled tonal plane.
  final Color groundShadow;

  /// Primary bold motif colour.
  final Color primary;

  /// Secondary flat motif colour.
  final Color secondary;

  /// Crisp light/highlight plane colour.
  final Color highlight;

  /// Deep shadow plane colour for graphic depth.
  final Color shadow;

  /// Localized lower-left shade behind typography only.
  final Color scrim;

  /// Label foreground ink (crisp white over rich sleeve colour).
  final Color ink;
}

/// Full visual specification for one mood or genre cover.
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
/// theme-aware bold palette.
abstract final class MoodArtCatalog {
  static const Map<MoodArtMotif, MoodArtSpec> specs = {
    // 1. Chill — ocean teal + sunlit aqua disc + deep tide waves
    MoodArtMotif.chill: MoodArtSpec(
      motif: MoodArtMotif.chill,
      seed: 0.04,
      dark: MoodArtPalette(
        ground: Color(0xFF13556B),
        groundShadow: Color(0xFF0C3B4D),
        primary: Color(0xFF5CE1E6),
        secondary: Color(0xFF1E8FA8),
        highlight: Color(0xFFD6FAFC),
        shadow: Color(0xFF082A38),
        scrim: Color(0xFF082633),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF157691),
        groundShadow: Color(0xFF0F566D),
        primary: Color(0xFF6EF0F2),
        secondary: Color(0xFF28A9C4),
        highlight: Color(0xFFE8FEFF),
        shadow: Color(0xFF0B3F52),
        scrim: Color(0xFF0A394A),
      ),
    ),

    // 2. Focus — Bauhaus royal cobalt + crisp blueprint ivory & indigo blocks
    MoodArtMotif.focus: MoodArtSpec(
      motif: MoodArtMotif.focus,
      seed: 0.11,
      dark: MoodArtPalette(
        ground: Color(0xFF22357A),
        groundShadow: Color(0xFF172559),
        primary: Color(0xFF6D8CFF),
        secondary: Color(0xFF3955BA),
        highlight: Color(0xFFDCE6FF),
        shadow: Color(0xFF101B42),
        scrim: Color(0xFF101A40),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF2E49A8),
        groundShadow: Color(0xFF203682),
        primary: Color(0xFF8AA4FF),
        secondary: Color(0xFF4D6CE0),
        highlight: Color(0xFFEDF2FF),
        shadow: Color(0xFF172863),
        scrim: Color(0xFF17275E),
      ),
    ),

    // 3. Workout — bold racing crimson + vermilion & electric amber chevrons
    MoodArtMotif.workout: MoodArtSpec(
      motif: MoodArtMotif.workout,
      seed: 0.19,
      dark: MoodArtPalette(
        ground: Color(0xFF911B24),
        groundShadow: Color(0xFF691119),
        primary: Color(0xFFFF5A36),
        secondary: Color(0xFFFFB703),
        highlight: Color(0xFFFFE5A3),
        shadow: Color(0xFF4A0A10),
        scrim: Color(0xFF4A0B11),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFC2272D),
        groundShadow: Color(0xFF941A20),
        primary: Color(0xFFFF6D3B),
        secondary: Color(0xFFFFC929),
        highlight: Color(0xFFFFF0BD),
        shadow: Color(0xFF6B0F15),
        scrim: Color(0xFF5C0E13),
      ),
    ),

    // 4. Party — vivid disco plum + electric magenta & hot gold wedges
    MoodArtMotif.party: MoodArtSpec(
      motif: MoodArtMotif.party,
      seed: 0.27,
      dark: MoodArtPalette(
        ground: Color(0xFF5B187D),
        groundShadow: Color(0xFF3E0F59),
        primary: Color(0xFFEC4899),
        secondary: Color(0xFFA855F7),
        highlight: Color(0xFFFDE047),
        shadow: Color(0xFF2B0840),
        scrim: Color(0xFF2B0A3E),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF7B21A8),
        groundShadow: Color(0xFF57157A),
        primary: Color(0xFFFF5CA8),
        secondary: Color(0xFFC084FC),
        highlight: Color(0xFFFEF08A),
        shadow: Color(0xFF3F0D5C),
        scrim: Color(0xFF3D0E57),
      ),
    ),

    // 5. Romance — deep velvet berry + coral-rose & blush interlocking lobes
    MoodArtMotif.romance: MoodArtSpec(
      motif: MoodArtMotif.romance,
      seed: 0.33,
      dark: MoodArtPalette(
        ground: Color(0xFF8C1D4B),
        groundShadow: Color(0xFF631234),
        primary: Color(0xFFFF6B9D),
        secondary: Color(0xFFC92A67),
        highlight: Color(0xFFFFD1E1),
        shadow: Color(0xFF470B24),
        scrim: Color(0xFF470B24),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFBA2560),
        groundShadow: Color(0xFF8C1A48),
        primary: Color(0xFFFF82AE),
        secondary: Color(0xFFE03F7D),
        highlight: Color(0xFFFFE0EB),
        shadow: Color(0xFF610F31),
        scrim: Color(0xFF5E0F30),
      ),
    ),

    // 6. Sad — rich storm-slate blue + crisp silver cloud & vivid rain streaks
    MoodArtMotif.sad: MoodArtSpec(
      motif: MoodArtMotif.sad,
      seed: 0.41,
      dark: MoodArtPalette(
        ground: Color(0xFF274469),
        groundShadow: Color(0xFF1A304D),
        primary: Color(0xFF7FB3E6),
        secondary: Color(0xFF426EA1),
        highlight: Color(0xFFDCEBFF),
        shadow: Color(0xFF112138),
        scrim: Color(0xFF112136),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF345E8F),
        groundShadow: Color(0xFF24456E),
        primary: Color(0xFF9AC9F5),
        secondary: Color(0xFF5484BA),
        highlight: Color(0xFFEBF4FF),
        shadow: Color(0xFF183152),
        scrim: Color(0xFF193252),
      ),
    ),

    // 7. Sleep — rich midnight indigo + luminous butter-moon & twilight clouds
    MoodArtMotif.sleep: MoodArtSpec(
      motif: MoodArtMotif.sleep,
      seed: 0.48,
      dark: MoodArtPalette(
        ground: Color(0xFF242B6E),
        groundShadow: Color(0xFF181D4F),
        primary: Color(0xFF8B99FF),
        secondary: Color(0xFF4B56B8),
        highlight: Color(0xFFFFF1C2),
        shadow: Color(0xFF10143B),
        scrim: Color(0xFF10143B),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF343EA1),
        groundShadow: Color(0xFF242C7A),
        primary: Color(0xFFA6B1FF),
        secondary: Color(0xFF5E6BD4),
        highlight: Color(0xFFFFF6D6),
        shadow: Color(0xFF1A205C),
        scrim: Color(0xFF1B215C),
      ),
    ),

    // 8. Commute — dusk burnt-orange + glowing gold sun & bold highway ribbons
    MoodArtMotif.commute: MoodArtSpec(
      motif: MoodArtMotif.commute,
      seed: 0.54,
      dark: MoodArtPalette(
        ground: Color(0xFF8C4312),
        groundShadow: Color(0xFF632D0A),
        primary: Color(0xFFFFB020),
        secondary: Color(0xFFD9641E),
        highlight: Color(0xFFFFF0B8),
        shadow: Color(0xFF401B05),
        scrim: Color(0xFF421C06),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFB85614),
        groundShadow: Color(0xFF8A3E0C),
        primary: Color(0xFFFFC233),
        secondary: Color(0xFFE8792A),
        highlight: Color(0xFFFFF5CC),
        shadow: Color(0xFF5C2807),
        scrim: Color(0xFF592607),
      ),
    ),

    // 9. Feel Good — warm sunlit saffron-amber + joyful coral & canary sunburst
    MoodArtMotif.feelGood: MoodArtSpec(
      motif: MoodArtMotif.feelGood,
      seed: 0.61,
      dark: MoodArtPalette(
        ground: Color(0xFF9C590A),
        groundShadow: Color(0xFF703E05),
        primary: Color(0xFFFFD13B),
        secondary: Color(0xFFFF7A3D),
        highlight: Color(0xFFFFF6C7),
        shadow: Color(0xFF4D2903),
        scrim: Color(0xFF4D2903),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFC4700C),
        groundShadow: Color(0xFF945106),
        primary: Color(0xFFFFDF59),
        secondary: Color(0xFFFF8C4D),
        highlight: Color(0xFFFFFAD6),
        shadow: Color(0xFF663604),
        scrim: Color(0xFF613303),
      ),
    ),

    // 10. Gaming — bold emerald cyber-green + crisp 3D mint/teal isometric cube
    MoodArtMotif.gaming: MoodArtSpec(
      motif: MoodArtMotif.gaming,
      seed: 0.67,
      dark: MoodArtPalette(
        ground: Color(0xFF0D5E49),
        groundShadow: Color(0xFF084234),
        primary: Color(0xFF34E8A8),
        secondary: Color(0xFF149C78),
        highlight: Color(0xFFC8FFEB),
        shadow: Color(0xFF052B22),
        scrim: Color(0xFF052B21),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF107D60),
        groundShadow: Color(0xFF0A5944),
        primary: Color(0xFF52F5BA),
        secondary: Color(0xFF1EB88E),
        highlight: Color(0xFFDBFFF2),
        shadow: Color(0xFF073D2F),
        scrim: Color(0xFF083D2F),
      ),
    ),

    // 11. Pop — bold Warhol berry-magenta + hot pink, coral & butter quadrants
    MoodArtMotif.pop: MoodArtSpec(
      motif: MoodArtMotif.pop,
      seed: 0.72,
      dark: MoodArtPalette(
        ground: Color(0xFF99175A),
        groundShadow: Color(0xFF6E0E40),
        primary: Color(0xFFFF5C9D),
        secondary: Color(0xFFFF965A),
        highlight: Color(0xFFFFE5B8),
        shadow: Color(0xFF4D082C),
        scrim: Color(0xFF4D092C),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFCC1F75),
        groundShadow: Color(0xFF991557),
        primary: Color(0xFFFF75AD),
        secondary: Color(0xFFFFA86E),
        highlight: Color(0xFFFFF0D4),
        shadow: Color(0xFF690D3B),
        scrim: Color(0xFF630D38),
      ),
    ),

    // 12. Rock — bold crimson-garnet + sharp scarlet & bone-white lightning peaks
    MoodArtMotif.rock: MoodArtSpec(
      motif: MoodArtMotif.rock,
      seed: 0.78,
      dark: MoodArtPalette(
        ground: Color(0xFF7D1628),
        groundShadow: Color(0xFF570D1B),
        primary: Color(0xFFFF385C),
        secondary: Color(0xFFB81D3A),
        highlight: Color(0xFFFFE4E9),
        shadow: Color(0xFF380710),
        scrim: Color(0xFF380710),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFAD1F38),
        groundShadow: Color(0xFF7D1528),
        primary: Color(0xFFFF5473),
        secondary: Color(0xFFD62B4A),
        highlight: Color(0xFFFFEFF2),
        shadow: Color(0xFF520C1A),
        scrim: Color(0xFF4F0C19),
      ),
    ),

    // 13. Hip-Hop — burnished bronze-ochre + iconic gold vinyl platter & tonearm
    MoodArtMotif.hipHop: MoodArtSpec(
      motif: MoodArtMotif.hipHop,
      seed: 0.84,
      dark: MoodArtPalette(
        ground: Color(0xFF614716),
        groundShadow: Color(0xFF422F0D),
        primary: Color(0xFFF2BE38),
        secondary: Color(0xFF9C721E),
        highlight: Color(0xFFFFF0BD),
        shadow: Color(0xFF261A06),
        scrim: Color(0xFF2B1E08),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF87621B),
        groundShadow: Color(0xFF614510),
        primary: Color(0xFFFFD04D),
        secondary: Color(0xFFBF8E2A),
        highlight: Color(0xFFFFF5D4),
        shadow: Color(0xFF3B2908),
        scrim: Color(0xFF3D2A09),
      ),
    ),

    // 14. Electronic — deep electric cerulean + vivid cyan & aqua synth waves
    MoodArtMotif.electronic: MoodArtSpec(
      motif: MoodArtMotif.electronic,
      seed: 0.91,
      dark: MoodArtPalette(
        ground: Color(0xFF0A4E75),
        groundShadow: Color(0xFF063654),
        primary: Color(0xFF29E3FF),
        secondary: Color(0xFF148EC2),
        highlight: Color(0xFFD1FAFF),
        shadow: Color(0xFF042238),
        scrim: Color(0xFF042236),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF0D6B9E),
        groundShadow: Color(0xFF094C73),
        primary: Color(0xFF4FEDFF),
        secondary: Color(0xFF22AEE0),
        highlight: Color(0xFFE5FCFF),
        shadow: Color(0xFF06334F),
        scrim: Color(0xFF06324D),
      ),
    ),

    // 15. Indie — rich forest-sage + warm terracotta sun & botanical hills
    MoodArtMotif.indie: MoodArtSpec(
      motif: MoodArtMotif.indie,
      seed: 0.08,
      dark: MoodArtPalette(
        ground: Color(0xFF2D5937),
        groundShadow: Color(0xFF1E3E26),
        primary: Color(0xFF8AD474),
        secondary: Color(0xFFE6784C),
        highlight: Color(0xFFF5F0D8),
        shadow: Color(0xFF132919),
        scrim: Color(0xFF132919),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF3B7849),
        groundShadow: Color(0xFF295934),
        primary: Color(0xFFA3E68E),
        secondary: Color(0xFFF28B5E),
        highlight: Color(0xFFFAF6E6),
        shadow: Color(0xFF1B3D23),
        scrim: Color(0xFF1A3B22),
      ),
    ),

    // 16. R&B — rich royal aubergine + sculpted silk orchid & champagne-pearl
    MoodArtMotif.rnb: MoodArtSpec(
      motif: MoodArtMotif.rnb,
      seed: 0.16,
      dark: MoodArtPalette(
        ground: Color(0xFF542273),
        groundShadow: Color(0xFF3A1552),
        primary: Color(0xFFD291FF),
        secondary: Color(0xFF8F45BD),
        highlight: Color(0xFFFFE5CC),
        shadow: Color(0xFF250B38),
        scrim: Color(0xFF260C38),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF702E99),
        groundShadow: Color(0xFF4F1E6E),
        primary: Color(0xFFE0ADFF),
        secondary: Color(0xFFA65BD6),
        highlight: Color(0xFFFFF0E0),
        shadow: Color(0xFF35134D),
        scrim: Color(0xFF35134C),
      ),
    ),

    // 17. Latin — vibrant terracotta-vermilion + fiesta saffron & crimson mosaic
    MoodArtMotif.latin: MoodArtSpec(
      motif: MoodArtMotif.latin,
      seed: 0.23,
      dark: MoodArtPalette(
        ground: Color(0xFF993014),
        groundShadow: Color(0xFF6E200C),
        primary: Color(0xFFFF922B),
        secondary: Color(0xFFE03131),
        highlight: Color(0xFFFFE066),
        shadow: Color(0xFF4A1306),
        scrim: Color(0xFF4A1306),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFC43F1A),
        groundShadow: Color(0xFF912C10),
        primary: Color(0xFFFFA94D),
        secondary: Color(0xFFF0483E),
        highlight: Color(0xFFFFEC99),
        shadow: Color(0xFF631C09),
        scrim: Color(0xFF5E1B08),
      ),
    ),

    // 18. K-Pop — vivid iris-violet + holographic pink, cyan & pearl crystal
    MoodArtMotif.kpop: MoodArtSpec(
      motif: MoodArtMotif.kpop,
      seed: 0.31,
      dark: MoodArtPalette(
        ground: Color(0xFF4B2185),
        groundShadow: Color(0xFF32145E),
        primary: Color(0xFFFF66B8),
        secondary: Color(0xFF66E3FF),
        highlight: Color(0xFFFFEBF7),
        shadow: Color(0xFF210B42),
        scrim: Color(0xFF210C40),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF652EB0),
        groundShadow: Color(0xFF471E82),
        primary: Color(0xFFFF80C4),
        secondary: Color(0xFF80ECFF),
        highlight: Color(0xFFFFFFFF),
        shadow: Color(0xFF2F1259),
        scrim: Color(0xFF2E1257),
      ),
    ),

    // 19. Jazz — iconic Blue Note cobalt + gleaming brass saxophone & spotlight
    MoodArtMotif.jazz: MoodArtSpec(
      motif: MoodArtMotif.jazz,
      seed: 0.39,
      dark: MoodArtPalette(
        ground: Color(0xFF163D73),
        groundShadow: Color(0xFF0E2952),
        primary: Color(0xFFF2B138),
        secondary: Color(0xFF2C66B0),
        highlight: Color(0xFFFFE7A8),
        shadow: Color(0xFF081A36),
        scrim: Color(0xFF081A36),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF1E549E),
        groundShadow: Color(0xFF143B73),
        primary: Color(0xFFFFC24D),
        secondary: Color(0xFF417FD1),
        highlight: Color(0xFFFFF0C7),
        shadow: Color(0xFF0D274D),
        scrim: Color(0xFF0E284D),
      ),
    ),

    // 20. Classical — warm walnut-mahogany + crisp ivory/ebony piano keys & gold
    MoodArtMotif.classical: MoodArtSpec(
      motif: MoodArtMotif.classical,
      seed: 0.46,
      dark: MoodArtPalette(
        ground: Color(0xFF573923),
        groundShadow: Color(0xFF3B2515),
        primary: Color(0xFFF2D8B1),
        secondary: Color(0xFFC9985A),
        highlight: Color(0xFFFFF7E8),
        shadow: Color(0xFF1F1209),
        scrim: Color(0xFF24150B),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF784F30),
        groundShadow: Color(0xFF54361F),
        primary: Color(0xFFF7E4C6),
        secondary: Color(0xFFDBA96B),
        highlight: Color(0xFFFFFAF0),
        shadow: Color(0xFF2B1A0D),
        scrim: Color(0xFF362112),
      ),
    ),

    // 21. Hindi — royal vermilion-maroon + marigold-gold lotus mandala & arch
    MoodArtMotif.hindi: MoodArtSpec(
      motif: MoodArtMotif.hindi,
      seed: 0.53,
      dark: MoodArtPalette(
        ground: Color(0xFF8C241A),
        groundShadow: Color(0xFF611610),
        primary: Color(0xFFFFB703),
        secondary: Color(0xFFE84A27),
        highlight: Color(0xFFFFF0B8),
        shadow: Color(0xFF420D09),
        scrim: Color(0xFF420D09),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFB53022),
        groundShadow: Color(0xFF852016),
        primary: Color(0xFFFFC933),
        secondary: Color(0xFFF5623B),
        highlight: Color(0xFFFFF5CC),
        shadow: Color(0xFF59130C),
        scrim: Color(0xFF57130C),
      ),
    ),

    // 22. Punjabi — vibrant peacock-teal + festive gold dhol drum & crimson ropes
    MoodArtMotif.punjabi: MoodArtSpec(
      motif: MoodArtMotif.punjabi,
      seed: 0.62,
      dark: MoodArtPalette(
        ground: Color(0xFF0E5E5C),
        groundShadow: Color(0xFF084040),
        primary: Color(0xFFFFB703),
        secondary: Color(0xFFE63946),
        highlight: Color(0xFFFFF2B8),
        shadow: Color(0xFF052929),
        scrim: Color(0xFF052929),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF127D7A),
        groundShadow: Color(0xFF0B5957),
        primary: Color(0xFFFFCA33),
        secondary: Color(0xFFF2525E),
        highlight: Color(0xFFFFF7D1),
        shadow: Color(0xFF073B3B),
        scrim: Color(0xFF073B3A),
      ),
    ),

    // 23. Metal — forged gunmetal-slate + sharp chrome-silver & crimson shards
    MoodArtMotif.metal: MoodArtSpec(
      motif: MoodArtMotif.metal,
      seed: 0.70,
      dark: MoodArtPalette(
        ground: Color(0xFF343E4F),
        groundShadow: Color(0xFF212836),
        primary: Color(0xFFC8D4E3),
        secondary: Color(0xFFE63946),
        highlight: Color(0xFFF1F5F9),
        shadow: Color(0xFF121720),
        scrim: Color(0xFF141922),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF47556B),
        groundShadow: Color(0xFF313C4E),
        primary: Color(0xFFDCE4F0),
        secondary: Color(0xFFF24B57),
        highlight: Color(0xFFFFFFFF),
        shadow: Color(0xFF1C2330),
        scrim: Color(0xFF1E2633),
      ),
    ),

    // 24. Folk — rich pine-cedar + warm honey acoustic guitar body & strings
    MoodArtMotif.folk: MoodArtSpec(
      motif: MoodArtMotif.folk,
      seed: 0.77,
      dark: MoodArtPalette(
        ground: Color(0xFF1E573B),
        groundShadow: Color(0xFF133D28),
        primary: Color(0xFFE6A756),
        secondary: Color(0xFF4CC488),
        highlight: Color(0xFFFFE9C4),
        shadow: Color(0xFF0C2619),
        scrim: Color(0xFF0C2619),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF27754E),
        groundShadow: Color(0xFF1B5438),
        primary: Color(0xFFF2BA6D),
        secondary: Color(0xFF63D99D),
        highlight: Color(0xFFFFF2DB),
        shadow: Color(0xFF113825),
        scrim: Color(0xFF113824),
      ),
    ),

    // 25. Blues — rich electric indigo-blue + sky-neon fretboard & gold dots
    MoodArtMotif.blues: MoodArtSpec(
      motif: MoodArtMotif.blues,
      seed: 0.85,
      dark: MoodArtPalette(
        ground: Color(0xFF163D8A),
        groundShadow: Color(0xFF0E2961),
        primary: Color(0xFF5CA3FF),
        secondary: Color(0xFF2B67D9),
        highlight: Color(0xFFFFD970),
        shadow: Color(0xFF081940),
        scrim: Color(0xFF081940),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF1F54BA),
        groundShadow: Color(0xFF153B87),
        primary: Color(0xFF7AB6FF),
        secondary: Color(0xFF3E7BF0),
        highlight: Color(0xFFFFE594),
        shadow: Color(0xFF0D275C),
        scrim: Color(0xFF0D2659),
      ),
    ),

    // 26. Reggae — deep jungle green + iconic gold/crimson diagonal ribbons & vinyl
    MoodArtMotif.reggae: MoodArtSpec(
      motif: MoodArtMotif.reggae,
      seed: 0.92,
      dark: MoodArtPalette(
        ground: Color(0xFF185E2B),
        groundShadow: Color(0xFF0F401C),
        primary: Color(0xFFFFC929),
        secondary: Color(0xFFE63946),
        highlight: Color(0xFF4CE073),
        shadow: Color(0xFF092610),
        scrim: Color(0xFF092611),
      ),
      light: MoodArtPalette(
        ground: Color(0xFF217D39),
        groundShadow: Color(0xFF165928),
        primary: Color(0xFFFFD64D),
        secondary: Color(0xFFF24B57),
        highlight: Color(0xFF69F08D),
        shadow: Color(0xFF0E3B1A),
        scrim: Color(0xFF0E3B1A),
      ),
    ),

    // 27. Country — rich canyon sienna + sunlit mesas & western star
    MoodArtMotif.country: MoodArtSpec(
      motif: MoodArtMotif.country,
      seed: 0.96,
      dark: MoodArtPalette(
        ground: Color(0xFF7D3B1B),
        groundShadow: Color(0xFF572610),
        primary: Color(0xFFF2994A),
        secondary: Color(0xFFB85425),
        highlight: Color(0xFFFFE4B5),
        shadow: Color(0xFF381708),
        scrim: Color(0xFF381708),
      ),
      light: MoodArtPalette(
        ground: Color(0xFFA64F24),
        groundShadow: Color(0xFF7A3717),
        primary: Color(0xFFFFB066),
        secondary: Color(0xFFD66A36),
        highlight: Color(0xFFFFF0D1),
        shadow: Color(0xFF4F210B),
        scrim: Color(0xFF4D200B),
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
    if (s.contains('pop') ||
        s.contains('decade') ||
        s.contains('90s') ||
        s.contains('2000s')) {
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
