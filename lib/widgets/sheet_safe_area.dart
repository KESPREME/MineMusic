// lib/widgets/sheet_safe_area.dart
//
// THE BOTTOM OF A BOTTOM SHEET. Every sheet ends above the SYSTEM's inset (the
// gesture bar or the buttons) and nothing else.
//
// A sheet opened from inside the shell inherits the MediaQuery of the shell
// Scaffold's body, and neither bottom value there is the system's:
//
//   padding.bottom      the height of the nav bar and pill (extendBody), which
//                       have stepped aside while a sheet is open;
//   viewPadding.bottom  0 (a Scaffold with a bottom bar removes it).
//
// A sheet padded by the first was cut off, with its last rows painted outside
// their box where taps do nothing, or ended in a hole. So the inset is read from
// the view itself.

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The system's inset at the bottom of the screen; 0 while the keyboard covers
/// it. The same inside the shell, on the player's navigator and above them.
double systemBottomInset(BuildContext context) {
  final view = View.of(context);
  return math.max(0.0, view.viewPadding.bottom - view.viewInsets.bottom) / view.devicePixelRatio;
}

/// A [SafeArea] for the content of a bottom sheet. Everything below it reads the
/// system's bottom inset from MediaQuery too, so a list in the sheet pads its
/// end by the same amount.
///
/// It does not lift the sheet above the keyboard: a sheet with a field pads
/// itself by `viewInsets.bottom` around this.
class SheetSafeArea extends StatelessWidget {
  const SheetSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottom = systemBottomInset(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(bottom: bottom),
        viewPadding: media.viewPadding.copyWith(bottom: bottom),
      ),
      child: SafeArea(top: false, child: child),
    );
  }
}
