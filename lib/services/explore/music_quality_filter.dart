import '../../models/track.dart';

/// What may appear as an Explore / Discover pick: a song, not a video about
/// one, an upload of one, or an hour of them.
///
/// Pure. Two kinds of title words: the ones that name another *version* or a
/// packaging of songs are rejected wherever they come from; the ones that can
/// also be part of a real song's name are only read in the shape an uploader
/// writes them, and give way to a release's own audio (see [_isRelease]).
class MusicQualityFilter {
  const MusicQualityFilter({this.requireCover = true});

  /// False for a Home shelf, which draws a placeholder for a missing cover
  /// and never drops a song for it.
  final bool requireCover;

  static const atv = 'MUSIC_VIDEO_TYPE_ATV';
  static const omv = 'MUSIC_VIDEO_TYPE_OMV';
  static const officialSource = 'MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC';
  static const ugc = 'MUSIC_VIDEO_TYPE_UGC';
  static const podcast = 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE';

  static const minLength = Duration(seconds: 60);
  static const maxLength = Duration(minutes: 10);

  /// The longest an "episode" may be and still be taken for a song.
  static const maxEpisodeSongLength = Duration(minutes: 8);

  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  bool accepts(Track track) => rejection(track) == null;

  /// Why [track] is not a pick, or null if it is one.
  String? rejection(Track track) {
    if (!_videoId.hasMatch(track.id)) return 'not-a-song';
    final title = track.trackName.trim();
    if (title.isEmpty || title == 'Unknown') return 'no-title';
    final artist = track.artistName.trim();
    if (_junkArtist(artist) || (_topicOnly(artist) && !_isArtist(track))) {
      return 'junk-artist';
    }
    if (requireCover && track.albumArtUrl.isEmpty) return 'no-cover';
    final length = track.length;
    final known = length != null && length > Duration.zero;
    if (known && (length < minLength || length > maxLength)) return 'length';

    final type = track.videoType;
    if (type == ugc) return 'ugc';
    // A music video counts from the artist's own channel only.
    if (type == omv && track.artistChannel == false) return 'user-upload';
    // YouTube files some labels' songs as episodes of a "show" (the label's
    // film playlist). Those are told from talk by the artist's own channel and
    // a song's length; everything else marked so is dropped.
    if (type == podcast &&
        !(track.artistChannel == true &&
            known &&
            length <= maxEpisodeSongLength &&
            !_episodeWords.hasMatch(title))) {
      return 'podcast';
    }

    if (_variants.hasMatch(title) || _variantArtists.hasMatch(artist)) {
      return 'variant';
    }
    // Words a release may carry as a real name are only held against an
    // upload.
    if (!_isRelease(track)) {
      if (_ambiguousVariants.hasMatch(title) ||
          _ambiguousVariantArtists.hasMatch(artist)) {
        return 'variant';
      }
      if (_videoWords.hasMatch(title)) return 'not-music';
      if (_spokenWords.hasMatch(title)) return 'spoken-word';
      // A lyric video is the artist's own only when it says so: "Official",
      // or a label's plain "(Lyric Video)" note.
      if (_lyricVideo.hasMatch(title) &&
          type != atv &&
          !(track.artistChannel == true &&
              (_official.hasMatch(title) ||
                  (_lyricVideoNote.hasMatch(title) && !title.contains('|'))))) {
        return 'lyric-upload';
      }
    }
    return null;
  }

  /// Whether a collection (album, playlist, mix) or untyped item's title /
  /// subtitle carries spam, non-music video, spoken-word, podcast, or variant
  /// upload signals. Reuses the exact same patterns as [rejection].
  static bool isSpamOrNonMusicText(String title, {String artist = ''}) {
    final t = title.trim();
    if (t.isEmpty || t == 'Unknown') return true;
    final a = artist.trim();
    if (_variants.hasMatch(t) ||
        _variantArtists.hasMatch(a) ||
        _collectionKaraoke.hasMatch(t)) {
      return true;
    }
    if (_ambiguousVariants.hasMatch(t) ||
        _ambiguousVariantArtists.hasMatch(a)) {
      return true;
    }
    if (_spokenWords.hasMatch(t)) return true;
    if (_videoWords.hasMatch(t)) return true;
    if (_episodeWords.hasMatch(t)) return true;
    if (_lyricVideo.hasMatch(t)) return true;
    if (a.isNotEmpty && _junkArtists.hasMatch(a)) return true;
    return false;
  }

  /// Audio from a release: its title is the label's, not an uploader's.
  bool _isRelease(Track track) =>
      track.videoType == officialSource ||
      (track.videoType == atv &&
          track.albumName.isNotEmpty &&
          track.albumName != 'Unknown Album');

  static bool _junkArtist(String artist) {
    if (artist.isEmpty) return true;
    final primary = artist.split(',').first.trim();
    return primary.isEmpty || _junkArtists.hasMatch(primary);
  }

  /// "Topic" alone is what an auto channel leaves behind, and also a DJ.
  static bool _topicOnly(String artist) =>
      artist.split(',').first.trim().toLowerCase() == 'topic';

  bool _isArtist(Track track) =>
      _isRelease(track) || track.artistChannel == true;

  static final _junkArtists = RegExp(
    r'^(unknown( artist)?|various uploads?|release\s*-\s*topic|-\s*topic'
    r'|[\d.,]+\s*[kmb]?\s*(views?|plays?|likes?|subscribers?)'
    r'|\d{1,3}(:\d{2}){1,2}|\d+ (min|sec)\b.*)$',
    caseSensitive: false,
  );

  /// Another version of a song, or many songs in one: never a pick.
  static final _variants = RegExp(
    [
      // karaoke in the shape of a label, not a song called "Karaoke"
      r'karaoke\s+(version|track|instrumental|video|song|with)',
      r'[(\[|\-–]\s*(\w+\s+)?karaoke\b',
      r'\bkaraoke\s*[)\]|]',
      r'\b8d\s+(audio|songs?|music|version)\b',
      r'[(\[|\-–]\s*8d\b',
      r'\bslowed\s*(\+|&|and|n|x)\s*reverb',
      r'[(\[|\-–~]\s*(slowed|sped[\s-]*up|reverb(ed)?)\b',
      r'\b(slowed|sped[\s-]*up)\s+(version|edit|audio|songs?|reverb)',
      r'\bslowed\s+reverb',
      r'[(\[|\-–]\s*nightcore\b',
      r'\bnightcore\s*([)\]|]|(version|mix|edit|remix)\b)',
      r'\bbass[\s-]*boost(ed)?\b',
      r'\b(whatsapp|insta(gram)?|video|love|sad)\s+status\b',
      r'\bstatus\s+video\b',
      r'#(shorts?|status|viral|reels?)\b',
      r'\b(audio|video|full|songs?)\s+juke[\s-]*box\b',
      r'\bjuke[\s-]*box\s*[)\]|]',
      r'[(\[|\-–]\s*juke[\s-]*box\b',
      r'\bfull\s+album\b',
      r'\b(top|best)\s+\d+\s+(\w+\s+)?(songs|hits)\b',
      r'\bnon[\s-]*stop\s+(\w+\s+)?(mashup|songs|mix|remix|party|hits)\b',
      r'\b\d+\s*hours?\s+(loop|version|of)\b',
      r'[(\[]\s*\d+\s*hours?\s*[)\]]',
    ].join('|'),
    caseSensitive: false,
  );

  static final _variantArtists = RegExp(r'karaoke', caseSensitive: false);
  static final _collectionKaraoke = RegExp(
    r'\bkaraoke\s+(hits|mix|playlist|collection|party|club|night|sing[\s-]*along)\b',
    caseSensitive: false,
  );

  /// Also the names of real songs and acts (100 gecs' "ringtone").
  static final _ambiguousVariants = RegExp(
    r'\b8d\b|\bnightcore\b|\bring[\s-]*tone\b|\ball\s+songs\b',
    caseSensitive: false,
  );
  static final _ambiguousVariantArtists = RegExp(
    r'nightcore|ringtone|\b8d\b',
    caseSensitive: false,
  );

  /// Recitations, sermons and speeches filed as music, in the words and shapes
  /// their uploaders use; a song may be called "Sermon" or "Speechless".
  static final _spokenWords = RegExp(
    [
      r'\brecitation\b',
      r'\btilaa?wat\b',
      r'\btilawah\b',
      r'\bsurah\s+\S',
      r"\bqur['’]?an\b",
      r'\bkhutbah?\b',
      r'\bpravachan\b',
      r'\baudio[\s-]*book\b',
      r'\b(full|motivational)\s+(sermon|speech)\b',
      r'\b(sermon|speech)\s*\|',
      r'\|\s*(sermon|speech)\b',
      'تلاو[ةت]',
      'سورة',
      'प्रवचन',
    ].join('|'),
    caseSensitive: false,
  );

  /// Videos around music. Words a song may also be called are only read with
  /// the company they keep in an upload's title.
  static final _videoWords = RegExp(
    [
      r'\breaction\s+(to|video|mashup)\b',
      r'\breacts?\s+to\b',
      r'[|(\[\-–]\s*reaction\b',
      r'\breaction\s*[|!)\]]',
      r'\btutorial\b',
      r'\bhow\s+to\s+(play|sing|dance)\b',
      r'\b(guitar|piano)\s+lesson\b',
      r'\bofficial\s+(\w+\s+)?(trailer|teaser)\b',
      r'\b(trailer|teaser)\s*[|)\]]',
      r'[|(\[\-–]\s*(official\s+)?(trailer|teaser)\b',
      r'\bteaser\s+trailer\b',
      r'[(\[]\s*(official\s+)?promo\s*[)\]]',
      r'\b(song|movie|video|official)\s+promo\b',
      r'[|\-–]\s*promo\b',
      r'\binterview\s+with\b',
      r'[|(\[\-–]\s*(exclusive\s+)?interview\b',
      r'\bvlog\b',
      r'\bgameplay\b',
      r'\bwalkthrough\b',
      r'\bunboxing\b',
      r'\bbehind\s+the\s+scenes\b',
      r'\bfull\s+movie\b',
      r'\b(movie|comedy)\s+scene\b',
      r'\bcover(ed)?\s+by\b',
      r'[(\[][^)\]]*\bcover\s*[)\]]',
      r'\bmash[\s-]*up\b',
      r'\bkaraoke\b(?=.*\S)(?<!^karaoke)',
      r'\bfan[\s-]*made\b',
    ].join('|'),
    caseSensitive: false,
  );

  static final _lyricVideo = RegExp(
    r'\blyric(s|al)?\s+video\b|\bwith\s+lyrics\b|\bw/\s*lyrics\b'
    r'|[(\[]\s*lyrics?\s*[)\]]|\blyrics?\s*\||\|\s*lyrical\b|\blyrical\s*[|:]',
    caseSensitive: false,
  );

  static final _lyricVideoNote = RegExp(
    r'[(\[]\s*lyric\s+video\s*[)\]]',
    caseSensitive: false,
  );

  static final _official = RegExp(r'\bofficial\b', caseSensitive: false);

  static final _episodeWords = RegExp(
    r'\bpodcast\b|\bepisode\b|\bep\.?\s*\d|\binterview\b|\btalk show\b',
    caseSensitive: false,
  );

  // --- One song, several uploads ----------------------------------------------

  /// Which of two uploads of a song to keep: the release's audio first.
  static int versionRank(Track track) => switch (track.videoType) {
        atv => 4,
        officialSource => 3,
        omv => 2,
        null => 1,
        _ => 0,
      };

  static final _packaging = RegExp(
    r'\s*[(\[{][^)\]}]*\b(official|video|audio|lyrics?|lyrical|visuali[sz]er'
    r'|feat|ft|featuring|from|movie|remaster(ed)?|hd|4k|mv|m/v)\b[^)\]}]*[)\]}]',
    caseSensitive: false,
  );
  static final _packagingTail = RegExp(
    r'\s*([|\-–]\s*(official|lyrics?|full (video|audio|song)|from\s+[\"\x27“‘]?\w)\b.*'
    r'|\s(feat|ft)\.\s.*)$',
    caseSensitive: false,
  );
  static final _notWords = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  /// The title without "(Official Video)" and the like. A remix or a live
  /// take keeps its name: it is another recording.
  static String cleanTitle(String title) {
    final clean = title
        .replaceAll(_packaging, '')
        .replaceAll(_packagingTail, '')
        .trim();
    return clean.isEmpty ? title.trim() : clean;
  }

  /// [cleanTitle] without any bracketed extra, for a line with little room.
  static String shortTitle(String title) {
    final clean = cleanTitle(title);
    final short = clean.replaceAll(_brackets, ' ').replaceAll(_spaces, ' ');
    return short.trim().isEmpty ? clean : short.trim();
  }

  static final _brackets = RegExp(r'[(\[{][^)\]}]*([)\]}]|$)');
  static final _spaces = RegExp(r'\s+');

  static String primaryArtist(String artist) => artist
      .split(RegExp(r',|\s&\s'))
      .first
      .replaceAll(RegExp(r'\s*-\s*topic$|vevo$', caseSensitive: false), '')
      .trim();

  /// The same for every upload of one song.
  static String songKey(Track track) {
    final artist = primaryArtist(track.artistName).toLowerCase();
    var title = cleanTitle(track.trackName).toLowerCase();
    // Videos are often titled "Artist - Song".
    if (artist.isNotEmpty && title.startsWith('$artist - ')) {
      title = title.substring(artist.length + 3);
    }
    return '${title.replaceAll(_notWords, ' ').trim()}'
        '|${artist.replaceAll(_notWords, ' ').trim()}';
  }
}
