// What Apple's public artist page says an artist looks like.

/// A photo, a name logo and colours, any of them possibly absent. The links
/// are kept as Apple writes them, with the size left open.
class ArtistArt {
  const ArtistArt({
    this.photo,
    this.photoWidth,
    this.photoHeight,
    this.logo,
    this.logoWidth,
    this.logoHeight,
    this.background,
    this.textColor,
    this.keyColor,
  });

  /// Link templates with `{w}`, `{h}`, `{c}` and `{f}`, and the size of the
  /// original.
  final String? photo;
  final int? photoWidth;
  final int? photoHeight;
  final String? logo;
  final int? logoWidth;
  final int? logoHeight;

  /// Colours of the photo, as ARGB.
  final int? background;
  final int? textColor;
  final int? keyColor;

  double? get photoAspect => _aspect(photoWidth, photoHeight);
  double? get logoAspect => _aspect(logoWidth, logoHeight);

  /// The photo with its longer side at most [px], never more than it has.
  String? photoUrl(int px) => _url(photo, photoWidth, photoHeight, px, 'jpg');

  /// The logo, as a PNG so that what is see-through stays so.
  String? logoUrl(int px) => _url(logo, logoWidth, logoHeight, px, 'png');

  static double? _aspect(int? w, int? h) =>
      w == null || h == null || w <= 0 || h <= 0 ? null : w / h;

  static String? _url(String? template, int? w, int? h, int px, String kind) {
    if (template == null || _aspect(w, h) == null) return null;
    final longer = w! > h! ? w : h;
    final scale = px < longer ? px / longer : 1.0;
    return template
        .replaceAll('{w}', '${(w * scale).round()}')
        .replaceAll('{h}', '${(h * scale).round()}')
        .replaceAll('{c}', 'bb')
        .replaceAll('{f}', kind);
  }

  Map<String, Object?> toJson() => {
        'photo': photo,
        'photoWidth': photoWidth,
        'photoHeight': photoHeight,
        'logo': logo,
        'logoWidth': logoWidth,
        'logoHeight': logoHeight,
        'background': background,
        'textColor': textColor,
        'keyColor': keyColor,
      };

  static ArtistArt? fromJson(Map<String, dynamic> json) => ArtistArt(
        photo: json['photo'] as String?,
        photoWidth: json['photoWidth'] as int?,
        photoHeight: json['photoHeight'] as int?,
        logo: json['logo'] as String?,
        logoWidth: json['logoWidth'] as int?,
        logoHeight: json['logoHeight'] as int?,
        background: json['background'] as int?,
        textColor: json['textColor'] as int?,
        keyColor: json['keyColor'] as int?,
      );
}
