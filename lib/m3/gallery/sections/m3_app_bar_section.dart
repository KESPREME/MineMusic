import 'package:flutter/material.dart';

import '../../components/m3_app_bar.dart';
import '../../motion/m3_spring.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../gallery_tape.dart';

/// Two app bars over short pages; the tape scrolls the first.
class M3AppBarSection extends StatefulWidget {
  const M3AppBarSection({super.key});

  @override
  State<M3AppBarSection> createState() => _M3AppBarSectionState();
}

class _M3AppBarSectionState extends State<M3AppBarSection>
    with SingleTickerProviderStateMixin {
  ValueNotifier<int>? _beat;
  final ScrollController _scroll = ScrollController();
  late final M3Spring _at =
      M3Spring(vsync: this, tolerance: M3Spring.pixels)
        ..addListener(_follow);

  void _follow() {
    if (_scroll.hasClients) _scroll.jumpTo(_at.value);
  }

  void _onBeat() => _at.animateTo(
      _beat!.value.isOdd ? 140 : 0, M3Motion.of(context).effectsSlow);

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
    _at.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _page(Widget bar, [ScrollController? controller]) => ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          height: 300,
          child: Material(
            child: CustomScrollView(
              primary: false,
              controller: controller,
              slivers: [
                bar,
                SliverList.builder(
                  itemCount: 12,
                  itemBuilder: (context, i) =>
                      ListTile(title: Text('Row ${i + 1}')),
                ),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final type = M3Type.of(context);
    Widget caption(String text) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(text, style: type.emphasized.titleSmall),
        );
    final more = IconButton(
      tooltip: 'More',
      onPressed: () {},
      icon: const Icon(Icons.more_vert_rounded),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        caption('Large, with subtitle'),
        _page(
          M3AppBar(title: 'Library', subtitle: '128 songs', actions: [more]),
          _scroll,
        ),
        caption('Long title, right to left'),
        Directionality(
          textDirection: TextDirection.rtl,
          child: _page(M3AppBar(
            title: 'Everything you have downloaded to listen to offline',
            leading: BackButton(onPressed: () {}),
            actions: [more],
          )),
        ),
      ],
    );
  }
}
