// lib/widgets/settings/settings_style.dart
//
// The few colours and text styles every Settings surface shares, so no page
// invents its own grey. Text that has to be read stays at 4.5:1 or better on
// the near-black ground and on the grouped fill.

import 'package:flutter/material.dart';

import '../../theme/amoled_theme.dart';
import '../../theme/app_font.dart';

abstract final class SettingsStyle {
  /// The page ground: near black, true black in pure-black mode.
  static Color canvas(BuildContext context) =>
      AmoledTheme.canvasOf(context, const Color(0xFF0C0C0F));

  /// Inset surfaces: white at 5 %.
  static const Color fill = Color(0x0DFFFFFF);

  /// Dividers and hairlines.
  static const Color hairline = Color(0x14FFFFFF);

  /// Line icons on the root list.
  static const Color icon = Color(0xB3FFFFFF); // 70 %

  /// Explanations under a title.
  static const Color secondary = Color(0x99FFFFFF); // 60 %

  /// The current value on the right of a row.
  static const Color value = Color(0x85FFFFFF); // 52 %

  /// Chevrons and other marks that carry no text.
  static const Color faint = Color(0x59FFFFFF); // 35 %

  static TextStyle title() => AppFont.style(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        height: 1.25,
      );

  static TextStyle detail() => AppFont.style(
        color: secondary,
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.35,
      );

  static TextStyle trailing() => AppFont.style(
        color: value,
        fontSize: 15,
        fontWeight: FontWeight.w500,
        height: 1.25,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  /// A quiet line naming the group below it.
  static TextStyle caption() => AppFont.style(
        color: secondary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        height: 1.3,
      );
}
