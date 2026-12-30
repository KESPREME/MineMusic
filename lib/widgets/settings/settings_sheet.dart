// lib/widgets/settings/settings_sheet.dart
//
// The bottom sheet Settings opens (custom colour, clear cache): one frame, one
// motion, lifted above the keyboard and scrollable when the screen is short.

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../design/tokens/space.dart';
import '../../theme/amoled_theme.dart';
import '../sheet_safe_area.dart';

Future<T?> showSettingsSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool draggable = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: draggable,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    sheetAnimationStyle: const AnimationStyle(
      duration: Motion.sheet,
      reverseDuration: Motion.pageExit,
      curve: Motion.enter,
      reverseCurve: Motion.exit,
    ),
    builder: (context) => _SheetFrame(child: builder(context)),
  );
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: AmoledTheme.surfaceOf(context, const Color(0xFF1A1A1F)),
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
        clipBehavior: Clip.antiAlias,
        child: SheetSafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
