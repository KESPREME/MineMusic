import 'package:flutter/material.dart';

import '../motion/m3_spring_builder.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';
import 'm3_tone.dart';

/// The search bar: a pill that tightens its corners and lifts its tone while it
/// has the keyboard.
class M3SearchField extends StatefulWidget {
  const M3SearchField({
    super.key,
    this.controller,
    this.focusNode,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
    this.onBack,
    this.trailing,
    this.loading,
    this.autofocus = false,
    this.enabled = true,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;

  /// Also what a screen reader calls the field.
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// What the back arrow does while focused. Without it the arrow lets the
  /// keyboard go.
  final VoidCallback? onBack;

  /// Such as a voice or filter button, after the clear button.
  final Widget? trailing;

  /// Shown at the end while results are on their way; the loading indicator.
  final Widget? loading;
  final bool autofocus;
  final bool enabled;

  @override
  State<M3SearchField> createState() => _M3SearchFieldState();
}

class _M3SearchFieldState extends State<M3SearchField> {
  TextEditingController? _ownText;
  FocusNode? _ownFocus;
  final ScrollController _scroll = ScrollController();

  TextEditingController get _text =>
      widget.controller ?? (_ownText ??= TextEditingController());
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    _text.addListener(_changed);
  }

  @override
  void didUpdateWidget(M3SearchField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_changed);
      _focus.addListener(_changed);
    }
    if (old.controller != widget.controller) {
      (old.controller ?? _ownText)?.removeListener(_changed);
      _text.addListener(_changed);
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.focusNode?.removeListener(_changed);
    widget.controller?.removeListener(_changed);
    _ownFocus?.dispose();
    _ownText?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _clear() {
    _text.clear();
    widget.onChanged?.call('');
    _focus.requestFocus();
  }

  Widget _button(
          String label, IconData icon, VoidCallback onTap, Color color) =>
      M3Press(
        onTap: onTap,
        semanticLabel: label,
        stateLayerColor: color,
        builder: (context, pressed, states) => Transform.scale(
          scale: 1 - .1 * pressed,
          child:
              SizedBox.square(dimension: 48, child: Icon(icon, color: color)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = M3Type.of(context).baseline.bodyLarge!;
    final focused = _focus.hasFocus;
    final quiet =
        widget.enabled ? scheme.onSurfaceVariant : m3DisabledContent(scheme);

    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        children: [
          const SizedBox(width: 4),
          if (focused)
            _button('Back', Icons.arrow_back_rounded,
                widget.onBack ?? _focus.unfocus, scheme.onSurface)
          else
            SizedBox.square(
                dimension: 48, child: Icon(Icons.search_rounded, color: quiet)),
          const SizedBox(width: 4),
          Expanded(
            // Outside the field's own node, so the hint names it even once
            // there is text.
            child: _EdgeFade(
              scroll: _scroll,
              child: Semantics(
                label: widget.hint,
                child: TextField(
                  scrollController: _scroll,
                  controller: _text,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  enabled: widget.enabled,
                  onChanged: widget.onChanged,
                  onSubmitted: widget.onSubmitted,
                  textInputAction: TextInputAction.search,
                  style: style.copyWith(
                      color: widget.enabled ? scheme.onSurface : quiet),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    hint: ExcludeSemantics(
                      child: Text(widget.hint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(color: quiet)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.loading case final loading?)
            SizedBox.square(dimension: 48, child: Center(child: loading)),
          if (_text.text.isNotEmpty && widget.enabled)
            _button('Clear', Icons.close_rounded, _clear, quiet),
          if (widget.trailing case final trailing?) trailing,
          const SizedBox(width: 4),
        ],
      ),
    );

    return M3SpringBuilder(
      target: focused ? 1 : 0,
      child: row,
      builder: (context, shape, child) => M3SpringBuilder(
        target: focused ? 1 : 0,
        spring: (m) => m.effectsDefault,
        child: child,
        builder: (context, tint, child) => Material(
          color: widget.enabled
              ? Color.lerp(scheme.surfaceContainerHigh,
                  scheme.surfaceContainerHighest, tint)
              : m3DisabledContainer(scheme),
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(M3Corners.extraLarge +
              (M3Corners.large - M3Corners.extraLarge) * shape),
          child: child,
        ),
      ),
    );
  }
}

/// Fades the ends of text longer than the field, on the sides where there is
/// more of it, so the end being typed at stays clear.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.scroll, required this.child});

  static const double _width = 18;

  final ScrollController scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Told after layout, so also when a longer text first overflows.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        (context as Element).markNeedsBuild();
        return false;
      },
      child: AnimatedBuilder(
        animation: scroll,
        child: child,
        builder: (context, child) {
          final at = scroll.hasClients && scroll.position.hasContentDimensions
              ? scroll.position
              : null;
          final before = at != null && at.extentBefore > 0.5;
          final after = at != null && at.extentAfter > 0.5;
          // Only their alpha counts.
          final solid = Theme.of(context).colorScheme.onSurface;
          final clear = solid.withValues(alpha: 0);
          return ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              final edge = (_width / bounds.width).clamp(0.0, 0.5);
              return LinearGradient(
                begin: rtl ? Alignment.centerRight : Alignment.centerLeft,
                end: rtl ? Alignment.centerLeft : Alignment.centerRight,
                stops: [0, edge, 1 - edge, 1],
                colors: [
                  before ? clear : solid,
                  solid,
                  solid,
                  after ? clear : solid,
                ],
              ).createShader(bounds);
            },
            child: child,
          );
        },
      ),
    );
  }
}
