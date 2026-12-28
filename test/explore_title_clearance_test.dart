// The full-screen Explore feed: the song's title and artist sit above whatever
// is at the bottom of the screen (nav bar, mini player, system navigation).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/explore/explore_feed_card.dart';
import 'package:music_streaming_app/presentation/explore/explore_tokens.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_palette.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';

Widget _card({required double chrome, required String title, double textScale = 1}) {
  final track = Track(
    id: 'aaa11111111',
    trackName: title,
    artistName: 'An Artist',
    albumName: 'An Album',
    albumArtUrl: '',
    previewUrl: '',
    duration: const Duration(minutes: 3),
    source: 'youtube',
  );
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: EdgeInsets.only(bottom: chrome),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: ExploreFeedCard(
            item: ExploreItem(
              track: track,
              reason: CandidateReason.regionalTrending,
              score: 1,
              source: 'test',
            ),
            palette: ExplorePalette.neutral,
            isCurrentTrack: false,
            isPlaying: false,
            isLiked: false,
            embedded: true,
            isActive: false,
            isSettled: false,
            onTogglePlay: () {},
            onOpenPlayer: () {},
            onOpenArtist: () {},
            onToggleLike: () {},
            onMore: () {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  const long = 'A very long song title that certainly takes two lines on a phone';
  for (final (chrome, what) in [
    (180.0, '3-button navigation with the mini player'),
    (112.0, 'gesture navigation'),
  ]) {
    for (final title in ['Short', long]) {
      testWidgets('the title block clears the chrome: $what, "${title.substring(0, 5)}"',
          (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_card(chrome: chrome, title: title, textScale: 1.3));
        await tester.pump(const Duration(seconds: 1));
        final block = find.byKey(const ValueKey('explore_pill_aaa11111111'));
        expect(tester.getRect(block).bottom,
            780 - chrome - ExploreTokens.titleGap);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
