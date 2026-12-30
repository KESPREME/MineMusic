import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/more/m3_sign_in_page.dart';
import 'package:music_streaming_app/screens/login_screen.dart' show LoginView;

import 'm3_screens_host.dart';

void main() {
  LoginView view({bool ready = true, VoidCallback? onConfirm}) => (
        webView: const Placeholder(),
        loading: !ready,
        pageReady: ready,
        checking: false,
        failed: false,
        hint: 'a hint',
        actionLabel: 'Use this profile',
        onConfirm: onConfirm,
      );

  testWidgets('the sign-in page offers the action once the page has painted',
      (tester) async {
    await pumpScreen(tester, M3SignInFrame(view(ready: false)));
    expect(find.text('Use this profile'), findsNothing);
    expect(find.byType(Placeholder), findsOneWidget);

    var asked = 0;
    await pumpScreen(tester, M3SignInFrame(view(onConfirm: () => asked++)));
    await tester.tap(find.text('Use this profile'));
    expect(asked, 1);
    expect(find.text('a hint'), findsOneWidget);
  });
}
