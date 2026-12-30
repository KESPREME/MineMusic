import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/m3_pull_refresh.dart';
import '../../tokens/m3_corners.dart';
import '../gallery_tape.dart';

/// Pull to refresh over a short list. A refresh ends when "Finish" is pressed;
/// on the tape odd beats start one and even beats end it.
class PullRefreshSection extends StatefulWidget {
  const PullRefreshSection({super.key});

  @override
  State<PullRefreshSection> createState() => _PullRefreshSectionState();
}

class _PullRefreshSectionState extends State<PullRefreshSection> {
  final _key = GlobalKey<M3PullRefreshState>();
  ValueNotifier<int>? _beat;
  Completer<void>? _running;
  int _done = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  void _onBeat() {
    if (_beat!.value.isOdd) {
      _key.currentState?.refresh();
    } else {
      _finish();
    }
  }

  Future<void> _refresh() {
    final running = Completer<void>();
    setState(() => _running = running);
    return running.future;
  }

  void _finish() {
    final running = _running;
    if (running == null) return;
    setState(() {
      _running = null;
      _done++;
    });
    running.complete();
  }

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Pull to refresh', style: theme.textTheme.titleLarge),
          Text('Refreshed $_done times', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _running == null ? null : _finish,
            child: const Text('Finish'),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 240,
            child: Material(
              color: theme.colorScheme.surfaceContainer,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(M3Corners.extraLarge),
              child: M3PullRefresh(
                key: _key,
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    ListTile(title: Text('Pull this list down')),
                    ListTile(
                        title: Text('A very long row title that has to wrap on '
                            'a narrow phone with large text')),
                    ListTile(title: Text('Paper Boats')),
                    ListTile(title: Text('Night Bus')),
                    ListTile(title: Text('Orchard')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
