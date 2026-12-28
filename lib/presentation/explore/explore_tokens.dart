/// Explore design tokens. No magic numbers in widgets.
library;

/// Explore design tokens. No magic numbers in widgets.
abstract class ExploreTokens {
  /// Horizontal page padding.
  static const double pagePadding = 20.0;

  /// Rotary chrome.
  static const double headerHeight = 56.0;
  static const double contentMaxWidth = 560.0;

  static const double vinylSize = 64.0;
  static const Duration snapDebounce = Duration(milliseconds: 120);

  /// Floating tab bar.
  static const double tabBarWidth = 220.0;
  static const double tabBarHeight = 56.0;

  /// Space between the feed's song title block and the shell's chrome.
  static const double titleGap = 16.0;

  /// The same for the standalone page, whose own floating tab bar is not part
  /// of the screen's insets.
  static const double ownTabBarClearance = 108.0;
}
