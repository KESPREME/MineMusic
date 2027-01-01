import 'package:flutter/animation.dart';
import 'package:flutter/widgets.dart';

/// Global motion vocabulary. One source of truth — screens must not invent
/// durations. Assign every animation to a purpose (state change, navigation,
/// spatial continuity, direct manipulation, playback feedback, loading,
/// content arrival) or remove it.
abstract final class Motion {
  // --- Durations ------------------------------------------------------------
  /// Micro-feedback: press, icon morph, haptic echo. 100–180 ms.
  static const Duration fast = Duration(milliseconds: 140);

  /// State transition: selection, chip activation, small color shifts.
  static const Duration normal = Duration(milliseconds: 220);

  /// Emphasized state: control cluster changes, artwork crossfade.
  static const Duration emphasized = Duration(milliseconds: 320);

  /// Surface expansion: mini-player growth, sheet settle.
  static const Duration sheet = Duration(milliseconds: 380);

  /// Page transition / large gesture completion. 300–500 ms.
  static const Duration page = Duration(milliseconds: 420);

  /// Ambient material morph: artwork-derived environment blend. Slow but rare.
  static const Duration ambient = Duration(milliseconds: 900);

  /// Track-change colour: the accent, backdrop and ambient tint settling to the
  /// new artwork's palette. One timing for every surface that follows the
  /// playing track, so they arrive together instead of one after another.
  static const Duration colour = Duration(milliseconds: 600);

  /// The seek bar's baton pass, as a transition moves the session on: the song
  /// that left drains away and the new one's fill comes in, in one movement.
  static const Duration baton = Duration(milliseconds: 640);

  /// How long a song may take to load before its play button says so: shorter
  /// loads pass without a spinner flashing up.
  static const Duration loadingDelay = Duration(milliseconds: 200);

  /// How long the old cover waits for the new one to be ready before a
  /// placeholder takes its place.
  static const Duration artPatience = Duration(seconds: 4);

  /// Route pop. Shorter than [page]: a page leaves the way it came, and faster
  /// than it arrived.
  static const Duration pageExit = Duration(milliseconds: 300);

  /// Step of an ambient loop (backdrop drift, glow): one redraw every 25 ms,
  /// about 40 fps. Slow decorative motion gains nothing from 120 Hz, and every
  /// frame it skips is heat saved.
  ///
  /// Why 25 ms and not 33: stepping shows once a loop's fastest point moves
  /// more than ~2 dp per step. The three-bar equalizer icon's tallest bar tip
  /// moves 2.3 dp (16 dp icon) to 2.6 dp (18 dp) per step at 33 ms, and 1.8 to
  /// 2.0 dp at 25 ms, which is also the gap BitChord uses for the same bars.
  /// Every loop on this clock keeps its fastest point under ~2 dp per step; the
  /// tests assert it.
  static const Duration ambientFrame = Duration(milliseconds: 25);

  /// How long a page is left alone after it arrives before shelves out of sight
  /// are built, and the breath between two of them (see `BuildAhead`).
  static const Duration quietStart = Duration(milliseconds: 900);
  static const Duration quietStep = Duration(milliseconds: 90);

  /// A screen's one-time entrance: the whole short stagger, first item to last.
  static const Duration entrance = Duration(milliseconds: 340);

  /// The one-shot mark on a row a search result led to: rises, holds, leaves.
  static const Duration highlight = Duration(milliseconds: 1600);

  /// One pass of a demonstration (the lyric timing sample), played when the
  /// setting it shows changes.
  static const Duration demo = Duration(milliseconds: 1400);

  /// The welcome: the logo drawing itself, one song becoming the next, three
  /// sung lines, a touched ribbon coming to rest, the landing in the app, and
  /// how long it stays alive when nobody touches it.
  static const Duration welcomeDraw = Duration(milliseconds: 1700);
  static const Duration welcomeMix = Duration(milliseconds: 3600);
  static const Duration welcomeSong = Duration(milliseconds: 7600);
  static const Duration welcomePluck = Duration(milliseconds: 1700);
  static const Duration welcomeLand = Duration(milliseconds: 1050);
  static const Duration welcomeBreath = Duration(seconds: 9);
  static const Duration welcomeAwake = Duration(seconds: 18);

  /// The last page of the welcome has come to rest; the app is built under it.
  static const Duration welcomeAtRest = Duration(milliseconds: 1200);

  /// A frame that took longer than this was not on time.
  static const Duration lateFrame = Duration(milliseconds: 34);

  /// How long something taken away can be had back.
  static const Duration undo = Duration(seconds: 5);
  /// The one drawing on Home's moment card coming to life, once, then still.
  static const Duration momentArt = Duration(milliseconds: 900);

  /// How long the card's first answer waits for the year in review.
  static const Duration momentPatience = Duration(milliseconds: 200);

  // --- Curves ----------------------------------------------------------------
  /// Content movement entering: decelerate strongly.
  static const Curve enter = Curves.easeOutCubic;

  /// Content movement exiting: accelerate.
  static const Curve exit = Curves.easeInCubic;

  /// Standard state easing.
  static const Curve standard = Curves.easeOutCubic;

  /// Something emptying out across a distance (the baton pass's old fill): it
  /// gets going gently and arrives gently.
  static const Curve drain = Curves.easeInOutCubic;

  /// The cover that leaves in a mix fading over the one that arrives: evenly,
  /// or, where the fade is a short one, at once and slower towards its end.
  static const Curve mixCover = Curves.easeInOut;
  static const Curve mixCoverShort = Curves.easeOut;

  /// Spring for physical surfaces (glass press, nav pill, sheets).
  static final SpringDescription spring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 520.0,
    ratio: 0.78,
  );

  /// Softer spring for large surfaces (player expansion).
  static final SpringDescription springSoft =
      SpringDescription.withDampingRatio(mass: 1.0, stiffness: 340.0, ratio: 0.85);

  /// Snappier spring for tiny glass elements.
  static final SpringDescription springSnappy =
      SpringDescription.withDampingRatio(mass: 0.8, stiffness: 760.0, ratio: 0.72);

  /// The now-playing panel (mini player to full screen and back): critically
  /// damped, stiffness 195, about 0.45 s, the pace of Apple Music's player
  /// sheet (BitChord's `SLIDE_STIFFNESS`). The spring `global_music_overlay.dart`
  /// drives the panel with. It leaves briskly and spends most of its time
  /// settling, which is when the eye is following the artwork home. A spring
  /// rather than a tween so an interrupted drag or tap carries its velocity
  /// through a reversal. Critically damped (c = 2 sqrt(k m)), so it never
  /// wobbles from rest.
  static final SpringDescription panelSpring =
      SpringDescription.withDampingRatio(mass: 1.0, stiffness: 195.0, ratio: 1.0);

  /// Approximate spring as a curve for TweenAnimationBuilder usage.
  static const Curve springCurve = Curves.easeOutBack;

  /// Overshoot for settle moments (mini-player landing).
  static const Curve settle = Curves.easeOutBack;

  /// Whole-screen route transitions (push and pop). Accelerates and decelerates
  /// without overshoot, so a page change never reads as a bounce (invariant 16).
  static const Curve pageCurve = Curves.easeInOutCubicEmphasized;

  // --- Reduced motion --------------------------------------------------------
  /// [d], or [Duration.zero] when the platform asks for no animations. Reduced
  /// motion collapses to the end state, it does not become a shorter animation.
  /// Read it where the duration is chosen, so the end state is the same either
  /// way.
  static Duration resolve(BuildContext context, Duration d) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : d;
}
