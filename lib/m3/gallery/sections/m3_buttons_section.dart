import 'package:flutter/material.dart';

import '../../components/m3_buttons.dart';
import '../../tokens/m3_corners.dart';
import '../gallery_finger.dart';

class M3ButtonsSection extends StatefulWidget {
  const M3ButtonsSection({super.key});

  @override
  State<M3ButtonsSection> createState() => _M3ButtonsSectionState();
}

class _M3ButtonsSectionState extends State<M3ButtonsSection> {
  bool _liked = false;
  bool _menu = false;

  Widget _like(M3IconButtonVariant variant, M3ButtonShape shape) =>
      M3IconButton(
        icon: Icons.favorite_border,
        selectedIcon: Icons.favorite,
        semanticLabel: 'Like',
        selected: _liked,
        variant: variant,
        shape: shape,
        size: M3ButtonSize.medium,
        onPressed: () => setState(() => _liked = !_liked),
      );

  Widget _split(M3ButtonVariant variant, M3ButtonSize size) => M3SplitButton(
        label: 'Play',
        icon: Icons.play_arrow,
        variant: variant,
        size: size,
        menuOpen: _menu,
        onPressed: () {},
        onMenu: () => setState(() => _menu = !_menu),
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: M3Corners.medium);
    Widget row(List<Widget> children) => Wrap(
          spacing: M3Corners.small,
          runSpacing: M3Corners.small,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Buttons', style: text.headlineSmall),
        gap,
        row([
          for (final size in M3ButtonSize.values)
            GalleryFinger(
              period: M3ButtonSize.values.length,
              phase: size.index,
              child: M3Button(
                  label: 'Play',
                  icon: Icons.play_arrow,
                  size: size,
                  onPressed: () {}),
            ),
        ]),
        gap,
        row([
          for (final variant in M3ButtonVariant.values)
            M3Button(label: variant.name, variant: variant, onPressed: () {}),
          for (final variant in M3ButtonVariant.values)
            M3Button(
                label: variant.name,
                variant: variant,
                shape: M3ButtonShape.square,
                onPressed: null),
        ]),
        gap,
        M3Button(
          label: 'Download every song in this very long playlist for later',
          icon: Icons.download,
          variant: M3ButtonVariant.tonal,
          onPressed: () {},
        ),
        gap,
        row([
          for (final variant in M3IconButtonVariant.values) ...[
            GalleryFinger(child: _like(variant, M3ButtonShape.round)),
            _like(variant, M3ButtonShape.square),
          ],
          for (final width in M3IconWidth.values)
            M3IconButton(
                icon: Icons.add,
                semanticLabel: 'Add',
                width: width,
                variant: M3IconButtonVariant.tonal,
                onPressed: () {}),
          const M3IconButton(
              icon: Icons.add,
              semanticLabel: 'Add',
              variant: M3IconButtonVariant.filled,
              onPressed: null),
        ]),
        gap,
        row([
          // The arrow half sits at the end.
          GalleryFinger(
            at: const Alignment(0.75, 0),
            child: _split(M3ButtonVariant.filled, M3ButtonSize.medium),
          ),
          _split(M3ButtonVariant.tonal, M3ButtonSize.small),
          _split(M3ButtonVariant.outlined, M3ButtonSize.extraSmall),
          Directionality(
            textDirection: TextDirection.rtl,
            child: _split(M3ButtonVariant.filled, M3ButtonSize.small),
          ),
        ]),
      ],
    );
  }
}
