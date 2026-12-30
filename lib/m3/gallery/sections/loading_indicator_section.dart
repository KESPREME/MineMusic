import 'package:flutter/material.dart';

import '../../components/m3_loading_indicator.dart';
import '../gallery_tape.dart';

/// The loader: free, contained, determinate, right to left and behind a gate.
/// On the tape every beat moves the progress and flips the gate.
class LoadingIndicatorSection extends StatefulWidget {
  const LoadingIndicatorSection({super.key});

  @override
  State<LoadingIndicatorSection> createState() =>
      _LoadingIndicatorSectionState();
}

class _LoadingIndicatorSectionState extends State<LoadingIndicatorSection> {
  bool _tapped = false;

  Widget _case(String caption, Widget loader) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          loader,
          const SizedBox(height: 4),
          Text(caption, style: Theme.of(context).textTheme.labelMedium),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      child: ValueListenableBuilder<int>(
        valueListenable: GalleryTape.of(context),
        builder: (context, beat, _) {
          final loading = _tapped != beat.isOdd;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Loading indicator', style: text.titleLarge),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  _case('Plain', const M3LoadingIndicator()),
                  _case('Contained', const M3LoadingIndicator(contained: true)),
                  _case('Determinate',
                      M3LoadingIndicator(progress: beat % 5 / 4)),
                  _case('Large',
                      const M3LoadingIndicator(contained: true, size: 96)),
                  _case(
                    'Right to left',
                    const Directionality(
                      textDirection: TextDirection.rtl,
                      child: M3LoadingIndicator(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => setState(() => _tapped = !_tapped),
                child: Text(loading ? 'Finish loading' : 'Load again'),
              ),
              SizedBox(
                height: 96,
                child: M3LoadingGate(
                  loading: loading,
                  child: Center(
                    child: Text(
                      'Your songs are here. A wait under 200 milliseconds '
                      'never shows the loader.',
                      style: text.bodyMedium,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
