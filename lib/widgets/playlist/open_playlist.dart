import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../m3/pages/detail/m3_own_playlist_page.dart';
import '../../models/playlist.dart';
import '../../providers/theme_provider.dart';
import '../../screens/user_playlist_detail_screen.dart';

/// Opens one of the listener's own playlists.
///
/// Each theme has its own live screen: edit, reorder, remove with undo, add
/// songs.
Future<void> openUserPlaylist(BuildContext context, Playlist playlist) {
  var materialYou = false;
  try {
    materialYou = Provider.of<ThemeProvider>(context, listen: false).isMaterialYou;
  } catch (_) {
    // No ThemeProvider above (a bare test host): glass is the default.
  }
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => materialYou
        ? M3OwnPlaylistPage(playlistId: playlist.id)
        : UserPlaylistDetailScreen(playlistId: playlist.id),
  ));
}
