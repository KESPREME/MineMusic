// Minimal stand-in per the API contract, so A1 compiles alone. The motion
// worker's file (A2) replaces this one at merge.

import 'package:flutter/widgets.dart';

class M3Motion {
  const M3Motion._();

  static const M3Motion expressive = M3Motion._();

  static M3Motion of(BuildContext context) => expressive;

  SpringDescription get effectsSlow => SpringDescription.withDampingRatio(
      mass: 1, stiffness: 800, ratio: 1);
}
