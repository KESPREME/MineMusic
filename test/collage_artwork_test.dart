import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/collage_artwork.dart';

/// The 2x2 playlist cover fills its box: no band of page colour above, below or
/// between the covers when the box is taller than two squares.
void main() {
  testWidgets('the four covers fill a tall box', (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 360,
          height: 400,
          child: CollageArtwork(
            collageUrls: ['a', 'b', 'c', 'd'],
            fallbackUrl: '',
          ),
        ),
      ),
    ));

    final covers = find.byType(CachedNetworkImage);
    expect(covers, findsNWidgets(4));
    for (var i = 0; i < 4; i++) {
      expect(tester.getSize(covers.at(i)), const Size(180, 200));
    }
  });
}
