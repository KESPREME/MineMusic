import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../presentation/home/home_collections.dart';
import '../../../presentation/home/home_playback.dart';
import '../../../presentation/home/home_presentation.dart';
import '../../../providers/music_provider.dart';
import '../../../services/home/home_models.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../../widgets/themed_album_detail_screen.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_snack.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import 'm3_cards.dart';
import '../library/m3_collection_sheet.dart';
import 'm3_play_collection.dart';

/// The page of an album or playlist id.
Widget m3CollectionPage(
  String id, {
  required String title,
  required String image,
  String? artist,
}) =>
    homeCollectionIdIsAlbum(id)
        ? ThemedAlbumDetailScreen(
            albumId: id,
            albumName: title,
            artistName: artist,
            albumImage: image)
        : ThemedPlaylistDetailScreen(
            playlistId: id, playlistName: title, playlistImage: image);

/// The page a feed item opens, or null when a tap does something else.
WidgetBuilder? m3HomeItemPage(HomeItem item) {
  switch (HomePlaybackController.actionFor(item)) {
    case HomePlayAction.navigateCollection:
      return (_) => m3CollectionPage(homeCollectionId(item),
          title: item.title,
          image: item.artworkUrl,
          artist: homeItemArtist(item));
    case HomePlayAction.navigateArtist:
      final browse = item.browseId;
      final known = browse != null && browse.startsWith('UC');
      return (_) => ThemedArtistDetailScreen(
            artistId: known ? browse : 'artist_${item.title}',
            artistName: item.title,
            artistImage: item.artworkUrl,
            searchByName: !known,
          );
    case HomePlayAction.playSong:
    case HomePlayAction.playVideo:
    case HomePlayAction.none:
      return null;
  }
}

/// A tap on a feed item that opens no page: it plays, or says why not.
void m3TapHomeItem(
  BuildContext context,
  HomeItem item, {
  required String sectionTitle,
  List<Track>? contextPlaylist,
}) {
  final action = HomePlaybackController.activate(context, item,
      sectionTitle: sectionTitle, contextPlaylist: contextPlaylist);
  if (action == HomePlayAction.none) {
    showM3Snack(context, message: 'Can\'t open "${item.title}" from here');
  }
}

void m3SongOptions(BuildContext context, Track track,
        {bool recentlyPlayed = false}) =>
    showM3SongSheet(context,
        track: track,
        origin: SongSheetOrigin.home,
        recentlyPlayed: recentlyPlayed);

/// What a hold on a feed item does; null when nothing.
VoidCallback? m3HoldHomeItem(BuildContext context, HomeItem item) {
  if (homeItemHasSongs(item)) {
    final music = context.read<MusicProvider>();
    return () => showM3CollectionSheet(
          context,
          title: item.title,
          subtitle: item.subtitle,
          cover: m3MenuCover(item.artworkUrl),
          collectionId: homeCollectionId(item),
          artistName: homeItemArtist(item),
          loadTracks: () => loadHomeCollectionTracks(music, item),
        );
  }
  final track = homeItemToTrack(item);
  return track == null ? null : () => m3SongOptions(context, track);
}

/// A play button on a cover whose songs have to be fetched first.
class M3PlayDisc extends StatefulWidget {
  const M3PlayDisc({
    super.key,
    required this.title,
    required this.load,
    this.play,
    this.emptyMessage,
  });

  final String title;
  final Future<List<Track>> Function() load;
  final Future<void> Function(MusicProvider music, List<Track> tracks)? play;
  final String? emptyMessage;

  @override
  State<M3PlayDisc> createState() => _M3PlayDiscState();
}

class _M3PlayDiscState extends State<M3PlayDisc> {
  bool _busy = false;

  Future<void> _play() async {
    setState(() => _busy = true);
    await m3PlayCollection(context,
        title: widget.title,
        load: widget.load,
        play: widget.play,
        emptyMessage: widget.emptyMessage);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 48,
        child: _busy
            ? const M3LoadingIndicator(
                contained: true, size: 40, semanticLabel: 'Loading')
            : M3IconButton(
                icon: Icons.play_arrow_rounded,
                semanticLabel: 'Play ${widget.title}',
                variant: M3IconButtonVariant.filled,
                onPressed: _play,
              ),
      );
}

/// A card of the feed: albums, playlists, artists, songs and videos.
class M3HomeItemCard extends StatelessWidget {
  const M3HomeItemCard({
    super.key,
    required this.item,
    required this.sectionTitle,
    required this.width,
    this.aspectRatio = 1,
    this.contextPlaylist,
  });

  final HomeItem item;
  final String sectionTitle;
  final double width;
  final double aspectRatio;
  final List<Track> Function()? contextPlaylist;

  @override
  Widget build(BuildContext context) {
    final artist = item.contentType == HomeContentType.artist;
    final music = context.read<MusicProvider>();
    final page = m3HomeItemPage(item);
    return M3Card(
      url: item.artworkUrl,
      title: item.title,
      subtitle: item.subtitle,
      width: width,
      aspectRatio: aspectRatio,
      corner: artist ? width / 2 : M3Corners.large,
      icon: switch (item.contentType) {
        HomeContentType.artist => Icons.person_rounded,
        HomeContentType.album => Icons.album_rounded,
        HomeContentType.playlist => Icons.queue_music_rounded,
        _ => Icons.music_note_rounded,
      },
      page: page,
      onTap: page != null
          ? null
          : () => m3TapHomeItem(context, item,
              sectionTitle: sectionTitle,
              contextPlaylist: contextPlaylist?.call()),
      onLongPress: m3HoldHomeItem(context, item),
      action: homeItemHasSongs(item)
          ? M3PlayDisc(
              title: item.title,
              load: () => loadHomeCollectionTracks(music, item))
          : null,
    );
  }
}
