import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// How the phone's status and navigation bars sit over the app: see-through,
/// light icons, and no scrim added by Android behind either of them (three
/// button navigation gets a translucent black band otherwise, which cut pictures
/// and labels in half). What the icons sit on is the app's own business: the
/// painted scroll-edge fades in `widgets/edge_scrim.dart`.
///
/// The style of every dark screen. Set once at start-up and by [SystemBarsStyle].
const SystemUiOverlayStyle kSystemUiStyle = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

/// [kSystemUiStyle] with dark icons, for Material You's light theme.
final SystemUiOverlayStyle kSystemUiStyleLight = kSystemUiStyle.copyWith(
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarIconBrightness: Brightness.dark,
);

/// Draws under both system bars, on every Android version.
void setUpSystemBars() {
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(kSystemUiStyle);
}

/// Keeps [kSystemUiStyle] in force whatever is on screen.
///
/// Flutter takes the style from the topmost annotation under each system bar,
/// and keeps the last one it saw when a page has none: an `AppBar` or a page
/// with its own style would leave its opaque bar behind. This one is painted
/// over everything, so it is always the topmost. It is never hit and draws
/// nothing.
class SystemBarsStyle extends StatelessWidget {
  const SystemBarsStyle({super.key, this.light = false, required this.child});

  /// The app is on a light theme.
  final bool light;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: light ? kSystemUiStyleLight : kSystemUiStyle,
              child: const SizedBox.expand(),
            ),
          ),
        ],
      );
}
