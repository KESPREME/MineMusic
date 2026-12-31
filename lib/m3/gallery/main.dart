import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/m3_press.dart';
import '../theme/m3_theme.dart';
import '../tokens/m3_color.dart';
import '../tokens/m3_type.dart';
import 'gallery_tape.dart';
import 'sections/carousel_section.dart';
import 'sections/chip_section.dart';
import 'sections/empty_section.dart';
import 'sections/loading_indicator_section.dart';
import 'sections/m3_app_bar_section.dart';
import 'sections/m3_button_group_section.dart';
import 'sections/m3_buttons_section.dart';
import 'sections/m3_connected_group_section.dart';
import 'sections/m3_dialog_section.dart';
import 'sections/m3_fab_menu_section.dart';
import 'sections/m3_mini_player_section.dart';
import 'sections/m3_nav_bar_section.dart';
import 'sections/m3_play_pause_section.dart';
import 'sections/m3_sheet_section.dart';
import 'sections/m3_slider_section.dart';
import 'sections/m3_snack_section.dart';
import 'sections/m3_toolbar_section.dart';
import 'sections/m3_volume_slider_section.dart';
import 'sections/m3_wavy_seek_bar_section.dart';
import 'sections/pull_refresh_section.dart';
import 'sections/search_field_section.dart';
import 'sections/shaped_art_section.dart';
import 'sections/shapes_section.dart';
import 'sections/switch_section.dart';
import 'sections/track_row_section.dart';

/// The component gallery, an entry point of its own and never part of the app:
/// `flutter build apk --profile -t lib/m3/gallery/main.dart`.
///
/// `--dart-define=GALLERY_MODE=light|dark|black` and
/// `--dart-define=GALLERY_PAGE=<n>` choose where it starts.
void main() => runApp(const M3Gallery());

/// One page of the gallery.
typedef GalleryPage = (String title, Widget section);

const List<GalleryPage> galleryPages = [
  ('Shapes', ShapesSection()),
  ('Nav bar', M3NavBarSection()),
  ('Mini player', M3MiniPlayerSection()),
  ('Sheets', M3SheetSection()),
  ('Dialogs', M3DialogSection()),
  ('Snack bars', M3SnackSection()),
  ('Fab menu', M3FabMenuSection()),
  ('Toolbars', M3ToolbarSection()),
  ('App bar', M3AppBarSection()),
  ('Play button', M3PlayPauseSection()),
  ('Button groups', M3ButtonGroupSection()),
  ('Connected groups', M3ConnectedGroupSection()),
  ('Buttons', M3ButtonsSection()),
  ('Seek bar', M3WavySeekBarSection()),
  ('Sliders', M3SliderSection()),
  ('Volume', M3VolumeSliderSection()),
  ('Rows', TrackRowSection()),
  ('Chips', ChipSection()),
  ('Switch', SwitchSection()),
  ('Search field', SearchFieldSection()),
  ('Empty', EmptySection()),
  ('Loader', LoadingIndicatorSection()),
  ('Carousel', CarouselSection()),
  ('Shaped art', ShapedArtSection()),
  ('Pull to refresh', PullRefreshSection()),
];

enum GalleryMode { light, dark, black }

/// Seeds a cover might give; the album button walks through them.
const List<Color> _covers = [
  M3Color.fallbackSeed,
  M3Color.sampleOchre,
  M3Color.sampleTeal,
  M3Color.sampleRose,
];

class M3Gallery extends StatefulWidget {
  const M3Gallery({super.key, this.pages = galleryPages, this.playing = true});

  final List<GalleryPage> pages;
  final bool playing;

  @override
  State<M3Gallery> createState() => _M3GalleryState();
}

class _M3GalleryState extends State<M3Gallery> {
  GalleryMode _mode = GalleryMode.values
          .asNameMap()[const String.fromEnvironment('GALLERY_MODE')] ??
      GalleryMode.dark;
  int _page = const int.fromEnvironment('GALLERY_PAGE');
  int _cover = 0;
  late bool _playing = widget.playing;

  @override
  Widget build(BuildContext context) {
    final brightness =
        _mode == GalleryMode.light ? Brightness.light : Brightness.dark;
    final black = _mode == GalleryMode.black;
    final page =
        widget.pages.isEmpty ? null : widget.pages[_page % widget.pages.length];
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: M3Theme.build(
          scheme: schemeFromSeed(_covers.first, brightness), black: black),
      home: M3AlbumTheme(
        scheme: schemeFromSeed(_covers[_cover], brightness),
        child: Builder(
          builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: (brightness == Brightness.light
                    ? SystemUiOverlayStyle.dark
                    : SystemUiOverlayStyle.light)
                .copyWith(
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness: brightness == Brightness.light
                  ? Brightness.dark
                  : Brightness.light,
            ),
            child: Scaffold(
              body: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    _bar(context, page?.$1 ?? 'Gallery'),
                    Expanded(
                      child: GalleryTape(
                        playing: _playing,
                        child: SingleChildScrollView(
                          key: ValueKey(_page),
                          padding: EdgeInsets.fromLTRB(16, 8, 16,
                              48 + MediaQuery.paddingOf(context).bottom),
                          child: MediaQuery.removePadding(
                            context: context,
                            removeBottom: true,
                            child: page?.$2 ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: M3Type.of(context).emphasized.titleMedium),
              ),
            ),
            _button(
                'Previous page', Icons.chevron_left_rounded, () => _turn(-1)),
            _button('Next page', Icons.chevron_right_rounded, () => _turn(1)),
            _button('Mode ${_mode.name}', Icons.contrast_rounded, () {
              setState(() => _mode = GalleryMode
                  .values[(_mode.index + 1) % GalleryMode.values.length]);
            }),
            _button('Next cover', Icons.palette_outlined, () {
              setState(() => _cover = (_cover + 1) % _covers.length);
            }),
            _button(
                _playing ? 'Stop tape' : 'Play tape',
                _playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                () => setState(() => _playing = !_playing)),
          ],
        ),
      );

  void _turn(int by) {
    if (widget.pages.isEmpty) return;
    setState(() => _page = (_page + by) % widget.pages.length);
  }

  Widget _button(String label, IconData icon, VoidCallback onTap) => M3Press(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, _, __) => Icon(icon),
      );
}
