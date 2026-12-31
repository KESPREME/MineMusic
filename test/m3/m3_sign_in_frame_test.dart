import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/more/m3_sign_in_page.dart';
import 'package:music_streaming_app/screens/login_screen.dart' show LoginView;

import 'm3_screens_host.dart';

void main() {
  LoginView view({bool ready = true, VoidCallback? onAction}) => (
        webView: const Placeholder(),
        covered: !ready,
        progress: null,
        host: ready ? 'music.youtube.com' : '',
        panel: ready,
        checking: false,
        failed: false,
        hint: 'a hint',
        actionLabel: 'Use this profile',
        onAction: onAction,
      );

  testWidgets('the sign-in page offers the action only when there is one',
      (tester) async {
    await pumpScreen(tester, M3SignInFrame(view(ready: false)));
    expect(find.text('Use this profile').hitTestable(), findsNothing);
    expect(find.byType(Placeholder), findsOneWidget);

    var asked = 0;
    await pumpScreen(tester, M3SignInFrame(view(onAction: () => asked++)));
    await tester.tap(find.text('Use this profile'));
    expect(asked, 1);
    expect(find.text('a hint'), findsOneWidget);
    expect(find.text('music.youtube.com'), findsOneWidget);
  });
}
