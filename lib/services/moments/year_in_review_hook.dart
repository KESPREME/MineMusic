// THE ONE PLACE the year in review is wired into the moments card.
//
// The year in review itself lives in lib/presentation/replay/year_replay.dart.

import 'dart:async';

import 'package:flutter/widgets.dart' show BuildContext;

import '../../presentation/replay/year_replay.dart';

class YearInReviewHook {
  const YearInReviewHook({required this.yearReady, required this.openYear});

  /// The year that is ready to be looked back on, or null.
  final Future<int?> Function(DateTime now) yearReady;

  /// Opens that year.
  final void Function(BuildContext context, int year) openYear;
}

void _open(BuildContext context, int year) =>
    unawaited(openYearReplay(context, year));

const YearInReviewHook kYearInReview =
    YearInReviewHook(yearReady: yearReadyToReview, openYear: _open);
