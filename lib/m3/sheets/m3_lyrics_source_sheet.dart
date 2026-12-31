import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../../services/lyrics/lyrics_service.dart';
import '../components/m3_loading_indicator.dart';
import 'm3_lyrics_order_sheet.dart';
import 'm3_sheet_parts.dart';

Future<void> openM3LyricsSource(BuildContext context) => openM3Sheet<void>(
      context,
      label: 'Lyrics source',
      expandable: true,
      builder: (_, controller) => _Sources(controller),
    );

/// This song's words from another source. Goes once the chosen one is on
/// screen.
class _Sources extends StatefulWidget {
  const _Sources(this.controller);

  final ScrollController controller;

  @override
  State<_Sources> createState() => _SourcesState();
}

class _SourcesState extends State<_Sources> {
  final LyricsService _lyrics = LyricsService();

  /// The source a choice is waiting on.
  LyricsProvider? _requested;

  /// Once leaving, never a second pop.
  bool _closing = false;

  void _choose(LyricsProvider source) {
    setState(() => _requested = source);
    unawaited(context.read<MusicProvider>().selectLyricsProvider(source));
  }

  void _closeOnceShown(LyricsProvider? current) {
    if (_closing || _requested == null || current != _requested) return;
    _closing = true;
    // Never from inside a build.
    scheduleMicrotask(() {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _order() async {
    await openM3LyricsOrder(context);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    final sources = [
      for (final s in _lyrics.providerOrder)
        if (_lyrics.isEnabled(s)) s,
    ];
    // A source starting or giving up does not notify the provider; it ticks
    // lyricsProgress.
    return ListenableBuilder(
      listenable: music.lyricsProgress,
      builder: (context, _) =>
          Selector<MusicProvider, (LyricsProvider?, bool, String)>(
        selector: (_, p) => (
          p.lyricsSourceProvider,
          p.isLoadingLyrics,
          sources.map((s) => p.lyricsStateOf(s).index).join(),
        ),
        builder: (context, data, _) {
          final (current, loading, _) = data;
          _closeOnceShown(current);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              M3SheetHeading(
                'Lyrics source',
                subtitle: current != null
                    ? 'Showing ${current.displayName}'
                    : loading
                        ? 'Searching…'
                        : 'No source yet',
                trailing: loading ? const M3LoadingIndicator(size: 32) : null,
              ),
              Expanded(
                child: M3SheetScroll(
                  controller: widget.controller,
                  children: [
                    if (sources.isEmpty)
                      const M3SheetGroup(children: [
                        M3SheetRow(label: 'No lyric sources are on'),
                      ])
                    else
                      M3SheetGroup(children: [
                        for (final source in sources)
                          _row(source, current, music.lyricsStateOf(source)),
                      ]),
                    M3SheetGroup(children: [
                      M3SheetRow(
                        icon: Icons.tune_rounded,
                        label: 'Sources and order',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _order,
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(
      LyricsProvider source, LyricsProvider? current, ProviderState state) {
    // Checked first: words from the cache never ran in this lookup.
    final shown = source == current;
    final missing = !shown && state == ProviderState.notFound;
    return M3SheetRow(
      key: ValueKey(source),
      leading: state == ProviderState.fetching
          ? const M3LoadingIndicator(size: 24, semanticLabel: 'Fetching')
          : Icon(shown || state == ProviderState.found
              ? Icons.check_rounded
              : missing
                  ? Icons.close_rounded
                  : Icons.search_rounded),
      label: source.displayName,
      detail: shown
          ? 'In use'
          : switch (state) {
              ProviderState.fetching => 'Fetching…',
              ProviderState.found => 'Found',
              ProviderState.notFound => 'Not found',
              ProviderState.notFetched => 'Tap to search',
            },
      active: shown,
      dimmed: missing,
      onTap: shown || missing ? null : () => _choose(source),
    );
  }
}
