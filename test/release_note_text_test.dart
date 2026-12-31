// Release notes reach the screen with markdown in them (`update.json` carries
// highlights and section items as written). None of the markers may show.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/widgets/update/release_notes_view.dart';
import 'package:music_streaming_app/widgets/update/update_copy.dart';

String _plain(String md) =>
    TextSpan(children: inlineSpans(md, Colors.red, [])).toPlainText();

void main() {
  test('markers are stripped and the words kept', () {
    const cases = {
      '**Equalizer** - 23 presets': 'Equalizer - 23 presets',
      '__Sleep__ timer': 'Sleep timer',
      'a *quiet* and _calm_ ~~old~~ player': 'a quiet and calm old player',
      '## New things': 'New things',
      'Fixed `setState` in [the docs](https://e.com/a)':
          'Fixed setState in the docs',
      'see <https://e.com> <br>now': 'see https://e.com now',
      '![shot](https://e.com/a.png)done': 'done',
      '**bold with `code` inside**': 'bold with code inside',
      'cut off **Equali\u2026': 'cut off Equali\u2026',
      // Not markdown.
      '5 * 3 * 2 and snake_case_name': '5 * 3 * 2 and snake_case_name',
      '`a_b **c**`': 'a_b **c**',
    };
    cases.forEach((md, want) => expect(_plain(md), want, reason: md));
  });

  test('bold is bold', () {
    final spans = inlineSpans('**Equalizer** - 23 presets', Colors.red, []);
    final bold = spans.first as TextSpan;
    expect(bold.style!.fontWeight, FontWeight.w800);
    expect(bold.toPlainText(), 'Equalizer');
  });

  testWidgets('no marker shows anywhere in the notes view', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ReleaseNotesView(
            notes: ReleaseNotes(
              title: '**Big** one',
              summary: 'A `new` **player**.',
              sections: [
                ReleaseSection(
                    title: '**New**',
                    icon: 'sparkle',
                    items: ['**Equalizer** - 23 presets']),
              ],
            ),
          ),
        ),
      ),
    ));
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('`', findRichText: true), findsNothing);
    expect(find.text('Equalizer - 23 presets', findRichText: true),
        findsOneWidget);
    expect(find.text('Big one'), findsOneWidget);
  });

  test('the update screen detail line is plain', () {
    final copy = describeUpdate(
      const UpdateState(
        status: UpdateStatus.available,
        release: ReleaseInfo(
          version: '1.2.0',
          build: 3,
          tag: 'v1.2.0',
          notes: ReleaseNotes(summary: '**Louder** and `faster`'),
        ),
      ),
      const AppInfo(versionName: '1.1.0', versionCode: 2),
      DateTime(2026),
    );
    expect(copy.detail, 'Louder and faster');
  });
}
