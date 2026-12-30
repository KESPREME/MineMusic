import 'package:flutter/material.dart';

import '../tokens/m3_haptics.dart';

/// A short word about something just done, with a way to take it back.
///
/// The messenger's own snack bar, so it is read out, stays for a screen reader
/// and, under an `M3BottomStack`, lands above the mini player. A new one
/// replaces the one on screen.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showM3Snack(
  BuildContext context, {
  required String message,
  VoidCallback? onUndo,
  String undoLabel = 'Undo',
}) {
  final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
  return messenger.showSnackBar(SnackBar(
    content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
    // With an action the framework would keep it until tapped.
    persist: false,
    action: onUndo == null
        ? null
        : SnackBarAction(
            label: undoLabel,
            onPressed: () {
              M3Haptics.commit();
              onUndo();
            },
          ),
  ));
}
