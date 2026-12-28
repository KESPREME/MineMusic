import 'package:flutter/material.dart';
import '../jelly_icon_button.dart';

import '../../design/tokens/space.dart';
import '../../theme/app_font.dart';
import 'glass_card.dart';
import 'settings_style.dart';

/// One searchable row in Settings.
class SettingsEntry {
  const SettingsEntry(this.id, this.keywords);

  final String id;

  /// Everything this row should be findable by: its title, its subtitle, and
  /// terms the user would actually type that are not on screen.
  ///
  /// Hidden keywords are the point of the feature. A row labelled "Cellular
  /// Quality" is what somebody looks for when they type "mobile data", and
  /// without a synonym the search looks broken even though it is working.
  final List<String> keywords;
}

/// Case-insensitive keyword index over Settings rows.
///
/// Pure and separate from the screen so the matching rules can be pinned by
/// tests. Substring rather than prefix, because people type fragments
/// ("qual") and expect to find things.
class SettingsSearchIndex {
  SettingsSearchIndex([this.query = '']);

  final String query;
  final Map<String, SettingsEntry> _entries = {};

  /// The trimmed query. An all-whitespace query is the same as no query, which
  /// is what stops a stray space from hiding the entire screen.
  String get needle => query.trim();

  bool get isFiltering => needle.isNotEmpty;

  /// Whether ANY registered row matched.
  ///
  /// Read only after every group has voted, so the empty state cannot claim
  /// "nothing matches" while a group further down the list has not voted yet.
  bool get anyMatch => _entries.values.any(_matches);

  void registerAll(Iterable<SettingsEntry> entries) {
    for (final entry in entries) {
      _entries[entry.id] = entry;
    }
  }

  /// Whether [id] should stay visible.
  ///
  /// An unregistered id stays VISIBLE. Failing open is deliberate: a row the
  /// index does not know about is a row we failed to annotate, and hiding every
  /// row we forgot is a much worse failure than showing one extra.
  bool matches(String id) {
    if (!isFiltering) return true;
    final entry = _entries[id];
    if (entry == null) return true;
    return _matches(entry);
  }

  /// Whether any of [ids] should stay visible.
  bool matchesAny(Iterable<String> ids) =>
      ids.isEmpty ? true : ids.any(matches);

  bool _matches(SettingsEntry entry) {
    final n = needle.toLowerCase();
    if (n.isEmpty) return true;
    return entry.keywords.any((k) => k.toLowerCase().contains(n));
  }
}

/// The search pill at the top of Settings.
///
/// Plain text with no debounce: the index is a handful of entries, so filtering
/// is instant and a debounce would only add latency to a list that is already
/// on screen.
class SettingsSearchField extends StatefulWidget {
  const SettingsSearchField({
    super.key,
    required this.onChanged,
    this.hint = 'Search settings',
  });

  final ValueChanged<String> onChanged;
  final String hint;

  @override
  State<SettingsSearchField> createState() => _SettingsSearchFieldState();
}

class _SettingsSearchFieldState extends State<SettingsSearchField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = AppFont.style(
        color: Colors.white, fontSize: 16, fontWeight: FontWeight.w500);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.screenX),
      child: GlassCard(
       radius: 24,
       child: TextField(
        controller: _controller,
        focusNode: _focus,
        onTapOutside: (_) => _focus.unfocus(),
        // Rebuilds on every keystroke. Without it the clear affordance never
        // appears while typing, because nothing marks this subtree dirty - the
        // suffix is decided from _controller.text, which is not an input the
        // build system watches.
        onChanged: (value) {
          setState(() {});
          widget.onChanged(value);
        },
        textInputAction: TextInputAction.search,
        textAlignVertical: TextAlignVertical.center,
        style: style,
        decoration: InputDecoration(
          hintText: widget.hint,
          hintStyle: style.copyWith(color: SettingsStyle.secondary),
          hintMaxLines: 1,
          prefixIcon: const Padding(
            padding: EdgeInsetsDirectional.only(start: 16, end: 10),
            child: Icon(Icons.search_rounded,
                color: SettingsStyle.secondary, size: 20),
          ),
          prefixIconConstraints:
              const BoxConstraints(minWidth: 46, minHeight: 48),
          suffixIcon: _controller.text.isEmpty
              ? null
              : JellyIconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close_rounded,
                      size: 18, color: SettingsStyle.secondary),
                  // Clears the field AND the filter: leaving text behind while
                  // the list is unfiltered is a state that reads as broken.
                  onPressed: () {
                    _controller.clear();
                    widget.onChanged('');
                    setState(() {});
                  },
                ),
          filled: true,
          // The pane behind is the fill.
          fillColor: Colors.transparent,
          isDense: true,
          constraints: const BoxConstraints(minHeight: 48),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          border: _pill,
          enabledBorder: _pill,
          focusedBorder: _pill,
        ),
       ),
      ),
    );
  }

  static final OutlineInputBorder _pill = OutlineInputBorder(
    borderRadius: BorderRadius.circular(Radii.pill),
    borderSide: BorderSide.none,
  );
}

/// Honest "nothing found" state, with the query echoed back.
///
/// Echoing matters: "No settings match" with no query shown leaves the user
/// guessing whether the app broke or they typed something odd.
class SettingsSearchEmpty extends StatelessWidget {
  const SettingsSearchEmpty({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: Spacing.screenX, vertical: Spacing.huge),
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded,
              size: 32, color: SettingsStyle.secondary),
          const SizedBox(height: Spacing.md),
          Text(
            'No settings match "$query"',
            textAlign: TextAlign.center,
            style: SettingsStyle.title(),
          ),
          const SizedBox(height: Spacing.xs),
          Text(
            'Try a word for what it does, like "data" or "black".',
            textAlign: TextAlign.center,
            style: SettingsStyle.detail(),
          ),
        ],
      ),
    );
  }
}
