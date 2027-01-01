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

/// Only a linked release counts. A column of plain text can be a view count.
String? releaseLink(dynamic runs) {
  if (runs is! List) return null;
  for (final run in runs) {
    final id = run?['navigationEndpoint']?['browseEndpoint']?['browseId'];
    if (id is String && (id.startsWith('MPREb') || id.startsWith('OLAK'))) {
      return id;
    }
  }
  return null;
}

String? rowReleaseLink(List columns) {
  for (final column in columns.skip(1)) {
    final id = releaseLink(column['musicResponsiveListItemFlexColumnRenderer']
        ?['text']?['runs']);
    if (id != null) return id;
  }
  return null;
}

/// A duration can be a fixed column or a standalone run in the byline.
int? songLengthMs(dynamic text) {
  if (text is! Map) return null;
  final runs = text['runs'];
  for (final value in [
    text['simpleText'],
    if (runs is List) for (final run in runs) run['text'],
  ]) {
    if (value is! String || !RegExp(r'^\d{1,3}:\d\d(:\d\d)?$').hasMatch(value)) {
      continue;
    }
    return value.split(':').fold<int>(0, (n, part) => 60 * n + int.parse(part)) * 1000;
  }
  return null;
}
