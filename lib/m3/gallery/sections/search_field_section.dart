import 'package:flutter/material.dart';

import '../../components/m3_search_field.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// The search bar: empty, typed, loading, disabled and RTL.
class SearchFieldSection extends StatefulWidget {
  const SearchFieldSection({super.key});

  @override
  State<SearchFieldSection> createState() => _SearchFieldSectionState();
}

class _SearchFieldSectionState extends State<SearchFieldSection> {
  final _focus = FocusNode();
  final _typed = TextEditingController(
      text: 'a very long search that runs past the end of the field');
  ValueNotifier<int>? _beat;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  void _onBeat() => _focus.hasFocus ? _focus.unfocus() : _focus.requestFocus();

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    _focus.dispose();
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('Search field',
                style: M3Type.of(context).emphasized.titleMedium),
          ),
          M3SearchField(focusNode: _focus, hint: 'Songs, albums, artists'),
          const SizedBox(height: 8),
          M3SearchField(
            controller: _typed,
            hint: 'Search',
            // Stand-in for the loading indicator.
            loading: const Icon(Icons.hourglass_top_rounded),
          ),
          const SizedBox(height: 8),
          const M3SearchField(hint: 'Disabled', enabled: false),
          const SizedBox(height: 8),
          const Directionality(
            textDirection: TextDirection.rtl,
            child: M3SearchField(hint: 'ابحث'),
          ),
        ],
      );
}
