import 'package:flutter/material.dart';

import '../../components/m3_mini_player.dart';
import '../../components/m3_nav_bar.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

const List<M3NavDestination> _places = [
  M3NavDestination(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home'),
  M3NavDestination(
      icon: Icons.explore_outlined,
      selectedIcon: Icons.explore_rounded,
      label: 'Explore'),
  M3NavDestination(
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
      label: 'Library'),
];

/// The nav bar and the stack: scroll the small page to fold the mini player.
class M3NavBarSection extends StatefulWidget {
  const M3NavBarSection({super.key});

  @override
  State<M3NavBarSection> createState() => _M3NavBarSectionState();
}

class _M3NavBarSectionState extends State<M3NavBarSection> {
  ValueNotifier<int>? _beat;
  int _index = 0;

  void _onBeat() => setState(() => _index = _beat!.value % _places.length);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    super.dispose();
  }

  Widget _nav({VoidCallback? onSearch}) => M3NavBar(
        destinations: _places,
        selectedIndex: _index,
        onSelected: (i) => setState(() => _index = i),
        onSearch: onSearch ?? () {},
      );

  @override
  Widget build(BuildContext context) {
    final type = M3Type.of(context);
    final colors = Theme.of(context).colorScheme;
    Widget caption(String text) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(text, style: type.emphasized.titleSmall),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        caption('Bottom stack (scroll it)'),
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            height: 420,
            child: M3BottomStack(
              resetOn: _index,
              body: ColoredBox(
                color: colors.surfaceContainerLow,
                child: ListView(
                  primary: false,
                  children: [
                    for (var i = 0; i < 20; i++)
                      ListTile(title: Text('Row ${i + 1}')),
                  ],
                ),
              ),
              mini: M3MiniPlayer(
                title: 'A long song title that runs out of room here',
                artist: 'Someone',
                playing: true,
                cover: ColoredBox(color: colors.tertiary),
                progress: const AlwaysStoppedAnimation(0.4),
                onTap: () {},
                onPlayPause: () {},
                onNext: () {},
              ),
              nav: _nav(),
            ),
          ),
        ),
        caption('Right to left'),
        Directionality(textDirection: TextDirection.rtl, child: _nav()),
        caption('No search'),
        M3NavBar(
          destinations: _places,
          selectedIndex: _index,
          onSelected: (i) => setState(() => _index = i),
        ),
      ],
    );
  }
}
