import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart' show PredictiveBackEvent;

import '../../../core/navigation/back_gesture.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';

/// Opens [page] the way settings move: a slide along one axis on a spring.
Future<T?> m3Push<T>(BuildContext context, Widget page) => Navigator.of(context)
    .push<T>(M3AxisRoute<T>(builder: (_) => page, motion: M3Motion.of(context)));

/// The new page slides in from the end and the covered one gives way.
class M3AxisRoute<T> extends PageRoute<T> {
  M3AxisRoute({required this.builder, required this.motion, super.settings});

  final WidgetBuilder builder;
  final M3Motion motion;

  static const double _shift = 0.3;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => M3Motion.pictureIn;

  @override
  Simulation createSimulation({required bool forward}) => SpringSimulation(
        motion.reduced ? motion.effectsDefault : motion.spatialDefault,
        controller?.value ?? (forward ? 0 : 1),
        forward ? 1 : 0,
        controller?.velocity ?? 0,
        snapToEnd: true,
      );

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: builder(context));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final sign = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    return _Back(
      route: this,
      child: AnimatedBuilder(
        animation: Listenable.merge([animation, secondaryAnimation]),
        child: RepaintBoundary(child: child),
        builder: (context, child) {
          final t = animation.value;
          final under = secondaryAnimation.value;
          final width = MediaQuery.sizeOf(context).width;
          final slide =
              motion.reduced ? 0.0 : (1 - t - under) * width * _shift * sign;
          return Opacity(
            opacity: (t * 2).clamp(0.0, 1.0) * (1 - under).clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(slide, 0), child: child),
          );
        },
      ),
    );
  }
}

/// Hands Android's back gesture to the route.
class _Back extends StatefulWidget {
  const _Back({required this.route, required this.child});

  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_Back> createState() => _BackState();
}

class _BackState extends State<_Back> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (backEvent.isButtonEvent ||
        !ownsBackGesture(route) ||
        !route.popGestureEnabled) {
      return false;
    }
    route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      widget.route
          .handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  @override
  void handleCommitBackGesture() => widget.route.handleCommitBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A yes or no question. True when the action was chosen.
Future<bool> m3Confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  IconData? icon,
}) async {
  final yes = await openM3Dialog<bool>(
    context,
    builder: (dialog) => M3Dialog(
      icon: icon,
      title: title,
      content: Text(message),
      actions: [
        M3Button(
          label: 'Cancel',
          variant: M3ButtonVariant.text,
          onPressed: () => Navigator.pop(dialog, false),
        ),
        M3Button(label: action, onPressed: () => Navigator.pop(dialog, true)),
      ],
    ),
  );
  return yes ?? false;
}

/// Asks for a short name. Null when given up.
Future<String?> m3AskName(
  BuildContext context, {
  required String title,
  String initial = '',
  int maxLength = 24,
}) =>
    openM3Dialog<String>(
      context,
      builder: (_) =>
          _NameDialog(title: title, initial: initial, maxLength: maxLength),
    );

class _NameDialog extends StatefulWidget {
  const _NameDialog(
      {required this.title, required this.initial, required this.maxLength});

  final String title;
  final String initial;
  final int maxLength;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _text =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => M3Dialog(
        title: widget.title,
        content: TextField(
          controller: _text,
          autofocus: true,
          maxLength: widget.maxLength,
          textCapitalization: TextCapitalization.sentences,
          style: M3Type.of(context)
              .baseline
              .bodyLarge!
              .copyWith(color: Theme.of(context).colorScheme.onSurface),
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.pop(context),
          ),
          M3Button(
              label: 'Save',
              onPressed: () => Navigator.pop(context, _text.text)),
        ],
      );
}
