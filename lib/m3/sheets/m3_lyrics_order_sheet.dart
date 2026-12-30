import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../../services/lyrics/lyrics_service.dart';
import '../components/m3_buttons.dart';
import '../components/m3_switch.dart';
import '../components/m3_track_row.dart' show M3RowPosition;
import '../tokens/m3_haptics.dart';
import '../tokens/m3_type.dart';
import 'm3_sheet_parts.dart';

/// Which sources are asked, and in what order. The lookup runs again once, when
/// the sheet has closed.
Future<void> openM3LyricsOrder(BuildContext context) async {
  final music = context.read<MusicProvider>();
  var changed = false;
  await openM3Sheet<void>(
    context,
    label: 'Sources and order',
    expandable: true,
    initialFraction: 0.75,
    builder: (_, controller) => _Order(controller, () => changed = true),
  );
  if (changed) music.refreshLyricsForSourceChange();
}

class _Order extends StatefulWidget {
  const _Order(this.controller, this.onChanged);

  final ScrollController controller;
  final VoidCallback onChanged;

  @override
  State<_Order> createState() => _OrderState();
}

class _OrderState extends State<_Order> {
  final LyricsService _lyrics = LyricsService();
  late List<LyricsProvider> _sources;
  late Set<LyricsProvider> _on;

  /// Said after a try to turn off the last one.
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _sources = [
      for (final s in _lyrics.providerOrder)
        if (s.isOffered) s,
    ];
    _on = Set.of(_lyrics.enabledProviders);
  }

  void _move(int from, int to) {
    setState(() => _sources.insert(to, _sources.removeAt(from)));
    unawaited(_lyrics.updateProviderOrder(_sources));
    widget.onChanged();
  }

  void _toggle(LyricsProvider source, bool value) {
    if (!value &&
        _on.contains(source) &&
        _on.where((s) => s.isOffered).length <= 1) {
      M3Haptics.commit();
      setState(() => _refused = true);
      return;
    }
    setState(() {
      _refused = false;
      value ? _on.add(source) : _on.remove(source);
    });
    unawaited(_lyrics.setProviderEnabled(source, value));
    widget.onChanged();
  }

  Future<void> _reset() async {
    final music = context.read<MusicProvider>();
    unawaited(music.setPrioritizeSyllableSync(
        LyricsService.prioritizeSyllableDefault));
    await _lyrics.resetProvidersToDefault();
    widget.onChanged();
    if (mounted) {
      setState(() {
        _refused = false;
        _load();
      });
    }
  }

  void _prefer(bool value) {
    unawaited(context.read<MusicProvider>().setPrioritizeSyllableSync(value));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final words = context
        .select<MusicProvider, bool>((p) => p.prioritizeSyllableSync);
    final scheme = Theme.of(context).colorScheme;
    return ReorderableListView.builder(
      scrollController: widget.controller,
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(bottom: 8),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          M3SheetHeading(
            'Sources and order',
            trailing: M3Button(
              label: 'Reset',
              variant: M3ButtonVariant.text,
              onPressed: _reset,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Sources are tried in this order. Drag to reorder them. The '
              'first one with lyrics wins, unless syllable lyrics come first.',
              style: M3Type.of(context)
                  .baseline
                  .bodyMedium!
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          M3SheetGroup(children: [
            M3SheetRow(
              label: 'Prioritize syllable lyrics',
              subtitle: 'Keep searching for word by word timing',
              trailing: M3Switch(
                value: words,
                onChanged: _prefer,
                semanticLabel: 'Prioritize syllable lyrics',
              ),
              onTap: () => _prefer(!words),
            ),
          ]),
          if (_refused)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'At least one source must stay on.',
                  style: M3Type.of(context)
                      .baseline
                      .bodyMedium!
                      .copyWith(color: scheme.error),
                ),
              ),
            ),
        ],
      ),
      itemCount: _sources.length,
      onReorderItem: _move,
      proxyDecorator: (child, index, animation) =>
          Material(type: MaterialType.transparency, child: child),
      itemBuilder: (context, i) {
        final source = _sources[i];
        final on = _on.contains(source);
        return Padding(
          key: ValueKey(source),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, M3SheetGroup.gap),
          child: M3SheetPlace(
            position: M3RowPosition.of(i, _sources.length),
            child: M3SheetRow(
              leading: ReorderableDragStartListener(
                index: i,
                // A screen reader moves rows by the list's own actions.
                child: const ExcludeSemantics(
                  child: SizedBox(
                    width: 32,
                    height: 48,
                    child: Icon(Icons.drag_indicator_rounded),
                  ),
                ),
              ),
              label: source.displayName,
              subtitle: source.description,
              dimmed: !on,
              trailing: M3Switch(
                value: on,
                onChanged: (value) => _toggle(source, value),
                semanticLabel: source.displayName,
              ),
              onTap: () => _toggle(source, !on),
            ),
          ),
        );
      },
    );
  }
}
