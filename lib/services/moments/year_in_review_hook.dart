// THE ONE PLACE the year in review is wired into the moments card.
//
// The year in review itself lives in lib/presentation/replay/year_replay.dart.
// Until it is wired here, no year card is ever shown.

import 'package:flutter/widgets.dart' show BuildContext;

class YearInReviewHook {
  const YearInReviewHook({required this.yearReady, required this.openYear});

  /// The year that is ready to be looked back on, or null.
  final Future<int?> Function(DateTime now) yearReady;

  /// Opens that year.
  final void Function(BuildContext context, int year) openYear;
}

Future<int?> _noYear(DateTime now) async => null;
void _openNothing(BuildContext context, int year) {}

/// Replace the two no-ops with the year in review's own functions.
const YearInReviewHook kYearInReview =
    YearInReviewHook(yearReady: _noYear, openYear: _openNothing);
