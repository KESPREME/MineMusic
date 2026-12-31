// lib/widgets/settings/settings_rows.dart
//
// The rows every Settings page is made of, on one pane of painted glass.
//
// A row is one thing to touch and one thing to hear: a switch row is announced
// as a single switch with its state, a row that goes somewhere as one button
// with its current value.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../liquid_switch.dart';
import 'glass_card.dart';
import 'settings_style.dart';

/// Where the divider under an icon row starts: under the text, not the icon.
const double kSettingsIconIndent = 16 + 22 + 14;

/// Rows on one surface, separated by hairlines that start at the text.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children, this.indent = 16});

  final List<Widget> children;
  final double indent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: GlassCard(
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: indent,
                    color: SettingsStyle.hairline,
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Set around a row that is shown away from its page (a search result): the
/// row then goes to its place instead of doing its own thing.
class SettingsRedirect extends InheritedWidget {
  const SettingsRedirect({super.key, required this.open, required super.child});

  final VoidCallback open;

  static VoidCallback? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsRedirect>()?.open;

  @override
  bool updateShouldNotify(SettingsRedirect oldWidget) => false;
}

/// A row that leads somewhere, with its current value on the right.
class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor,
    this.marker,
    required this.onTap,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Color? valueColor;

  /// A small dot before the value (an update is waiting).
  final Widget? marker;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tap = SettingsRedirect.of(context) ?? onTap;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 22, color: SettingsStyle.icon),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: SettingsStyle.title()),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: SettingsStyle.detail()),
                    ],
                  ],
                ),
              ),
              if (marker != null) ...[const SizedBox(width: 8), marker!],
              if (value != null && value!.isNotEmpty) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * 0.4),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SettingsStyle.trailing()
                        .copyWith(color: valueColor ?? SettingsStyle.value),
                  ),
                ),
              ],
              if (tap != null) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded,
                    size: 20, color: SettingsStyle.faint),
              ],
            ],
          ),
        ),
      ),
    );
    if (tap == null) return MergeSemantics(child: row);
    void go() {
      HapticFeedback.lightImpact();
      tap();
    }

    return Semantics(
      container: true,
      button: true,
      label: [title, if (value != null) value!, if (subtitle != null) subtitle!]
          .join(', '),
      onTap: go,
      excludeSemantics: true,
      child: _RowPress(onTap: go, child: row),
    );
  }
}

/// A whole row is the target; it lights under the finger rather than shrinking
/// inside its pane.
class _RowPress extends StatelessWidget {
  const _RowPress({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => PressHighlight(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: child,
        ),
      );
}

/// A title, what it does, and a switch: one target, one spoken switch.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    void toggle() {
      HapticFeedback.lightImpact();
      onChanged(!value);
    }

    return Semantics(
      container: true,
      toggled: value,
      label: title,
      hint: subtitle,
      onTap: toggle,
      excludeSemantics: true,
      child: _RowPress(
        onTap: toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: SettingsStyle.title()),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!, style: SettingsStyle.detail()),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                LiquidSwitch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A title and a line about it, with a wider control underneath.
class SettingsBlock extends StatelessWidget {
  const SettingsBlock({
    super.key,
    required this.title,
    this.detail,
    required this.child,
  });

  final String title;
  final String? detail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: SettingsStyle.title()),
          if (detail != null) ...[
            const SizedBox(height: 3),
            Text(detail!, style: SettingsStyle.detail()),
          ],
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}
