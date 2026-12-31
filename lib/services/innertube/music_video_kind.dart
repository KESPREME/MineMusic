/// `musicVideoType` of a watch endpoint: a release's audio, an artist's video,
/// or a user's upload.
String? videoTypeOf(dynamic endpoint) {
  final type = endpoint?['watchEndpoint']
          ?['watchEndpointMusicSupportedConfigs']?['watchEndpointMusicConfig']
      ?['musicVideoType'];
  return type is String ? type : null;
}

/// Whether a credit line links an artist (true) or only a user's channel
/// (false). Null when it links neither.
bool? artistChannelOf(dynamic runs) {
  if (runs is! List) return null;
  bool? found;
  for (final run in runs) {
    final page = run?['navigationEndpoint']?['browseEndpoint']
                ?['browseEndpointContextSupportedConfigs']
            ?['browseEndpointContextMusicConfig']?['pageType']
        ?.toString();
    if (page == null) continue;
    if (page.contains('ARTIST')) return true;
    if (page.contains('USER_CHANNEL')) found = false;
  }
  return found;
}
