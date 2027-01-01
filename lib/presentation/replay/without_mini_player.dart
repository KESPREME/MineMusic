import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';

/// Runs [show] with the mini player away, so it does not lie over a screen that
/// is the whole phone's, and puts it back as it was.
Future<T> withoutMiniPlayer<T>(
    BuildContext context, Future<T> Function() show) async {
  MusicProvider? music;
  try {
    music = context.read<MusicProvider>();
  } on ProviderNotFoundException {
    // A screen shown on its own.
  }
  final was = music?.hideMiniPlayer ?? true;
  music?.setHideMiniPlayer(true);
  try {
    return await show();
  } finally {
    if (!was) music?.setHideMiniPlayer(false);
  }
}
