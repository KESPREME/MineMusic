// The sign-in page over a made-up web view, in both looks.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/more/m3_sign_in_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/presentation/auth/sign_in_browser.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/login_screen.dart';
import 'package:music_streaming_app/services/account_identity_service.dart';
import 'package:music_streaming_app/services/auth_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';

final _google = Uri.parse('https://accounts.google.com/v3/signin/identifier');
final _music = Uri.parse('https://music.youtube.com/');

class _Browser implements SignInBrowser {
  final emptied = <Completer<void>>[];
  bool holdEmpty = false;
  final views = <({Uri url, String? agent})>[];
  late SignInBrowserEvents events;
  Uri? at;
  Object? loggedIn;
  bool cookie = false;
  int reloads = 0;

  @override
  Future<void> empty() {
    cookie = false;
    final done = Completer<void>();
    emptied.add(done);
    if (!holdEmpty) done.complete();
    return done.future;
  }

  @override
  Future<String?> userAgent() async =>
      'Mozilla/5.0 (Linux; Android 15; X; wv) Version/4.0 Chrome/131.0 Mobile';

  @override
  Widget view(Uri url, SignInBrowserEvents events,
      {Key? key, String? userAgent}) {
    this.events = events;
    views.add((url: url, agent: userAgent));
    return SizedBox.expand(key: key);
  }

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<Uri?> url() async => at;

  @override
  Future<Map<String, dynamic>?> config() async => {'LOGGED_IN': loggedIn};

  @override
  Future<List<AuthCookie>> cookies() async => [
        if (cookie) const AuthCookie(name: 'SAPISID', value: 'made-up'),
      ];

  void open(Uri url) {
    at = url;
    events.onStarted(url);
    events.onPainted(url);
    events.onFinished(url);
  }
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final m3 in [false, true]) {
    group(m3 ? 'Material You' : 'Glass', () {
      late _Browser browser;
      late List<List<AuthCookie>> checked;

      Future<void> pump(WidgetTester tester, {bool hold = false}) async {
        browser = _Browser()..holdEmpty = hold;
        checked = [];
        await tester.pumpWidget(Provider<MusicProvider?>.value(
          value: null,
          child: MaterialApp(
            theme: m3
                ? M3Theme.build(
                    scheme: ColorScheme.fromSeed(
                        seedColor: const Color(0xFF6750A4),
                        brightness: Brightness.dark),
                    black: false)
                : GlassTheme.build(AccentColors.peach),
            home: LoginScreen(
              browser: browser,
              validate: ({required cookies, pageProfile}) async {
                checked.add(cookies);
                return const AccountSignInOutcome.failure('Not that one.');
              },
              frame: m3 ? (_, view) => M3SignInFrame(view) : null,
            ),
          ),
        ));
        await tester.pump();
      }

      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      Future<void> close(WidgetTester tester) =>
          tester.pumpWidget(const SizedBox());

      Finder button(String label) => find.text(label).hitTestable();

      testWidgets('nothing loads before the old session is gone',
          (tester) async {
        await pump(tester, hold: true);
        expect(browser.views, isEmpty);
        browser.emptied.single.complete();
        await tester.pump();
        expect(browser.views.single.url.host, 'accounts.google.com');
        expect(browser.views.single.agent, isNull);
        await close(tester);
      });

      testWidgets('on Google\'s page there is no profile to use',
          (tester) async {
        await pump(tester);
        // Even with a cookie that could sign.
        browser.cookie = true;
        browser.open(_google);
        await settle(tester);
        await tester.pump(const Duration(seconds: 4));
        expect(button('Use this profile'), findsNothing);
        expect(find.text('accounts.google.com'), findsOneWidget);
        expect(browser.views, hasLength(1));
        expect(browser.reloads, 0);
        await close(tester);
      });

      testWidgets('back signed out: says so, and starts over when asked',
          (tester) async {
        await pump(tester);
        browser.loggedIn = false;
        browser.open(_music);
        await settle(tester);
        expect(button('Use this profile'), findsNothing);
        await tester.tap(button('Sign in with Google'));
        await settle(tester);
        expect(browser.emptied, hasLength(2));
        expect(browser.views, hasLength(2));
        await close(tester);
      });

      testWidgets('signed in: the profile can be used, once', (tester) async {
        await pump(tester);
        browser
          ..loggedIn = true
          ..cookie = true;
        browser.open(_music);
        await settle(tester);
        await tester.tap(button('Use this profile'));
        await settle(tester);
        expect(checked.single.single.name, 'SAPISID');
        expect(find.text('Not that one.'), findsOneWidget);
        // And may be tried again.
        expect(button('Use this profile'), findsOneWidget);
        await close(tester);
      });

      testWidgets('a page that is not had can be asked for again',
          (tester) async {
        await pump(tester);
        browser.events.onStarted(_google);
        browser.events.onUnreachable();
        await settle(tester);
        expect(find.textContaining("didn't load"), findsOneWidget);
        await tester.tap(button('Try again'));
        await settle(tester);
        expect(browser.views, hasLength(2));
        await close(tester);
      });

      testWidgets('a page that never comes is given up on', (tester) async {
        await pump(tester);
        browser.events.onStarted(_google);
        await tester.pump(const Duration(seconds: 31));
        await settle(tester);
        expect(find.textContaining('too long'), findsOneWidget);
        await close(tester);
      });

      testWidgets('what cannot be emptied is not signed in with',
          (tester) async {
        await pump(tester, hold: true);
        browser
          ..cookie = true
          ..emptied.single.complete();
        await settle(tester);
        expect(browser.views, isEmpty);
        await tester.tap(button('Try again'));
        browser.emptied.last.complete();
        await settle(tester);
        expect(browser.views, hasLength(1));
        await close(tester);
      });

      testWidgets('late word of the page before does not count',
          (tester) async {
        await pump(tester);
        browser.open(_google);
        browser
          ..at = _music
          ..loggedIn = false;
        browser.events
          ..onStarted(_music)
          ..onFinished(_google);
        // The wait for the new page goes on.
        await tester.pump(const Duration(seconds: 31));
        await settle(tester);
        expect(find.textContaining('too long'), findsOneWidget);
        await close(tester);
      });

      testWidgets('refused as a web view: tried again as Chrome',
          (tester) async {
        await pump(tester);
        browser.open(Uri.parse('https://accounts.google.com/v3/signin/rejected'));
        await settle(tester);
        expect(browser.views, hasLength(2));
        expect(browser.views.last.agent, isNot(contains('wv')));
        browser.open(Uri.parse('https://accounts.google.com/v3/signin/rejected'));
        await settle(tester);
        expect(browser.views, hasLength(2));
        expect(find.textContaining('WebView'), findsOneWidget);
        await close(tester);
      });

      testWidgets('closed while a page is on its way', (tester) async {
        await pump(tester);
        browser.events.onStarted(_google);
        await close(tester);
        browser.open(_google);
        await tester.pump(const Duration(seconds: 40));
        expect(tester.takeException(), isNull);
      });
    });
  }

  test('what the page says is read however it comes over', () {
    const plain = '{"LOGGED_IN":true}';
    for (final raw in [plain, r'"{\"LOGGED_IN\":true}"', {'LOGGED_IN': true}]) {
      expect(InAppSignInBrowser.decodeLoose(raw), {'LOGGED_IN': true});
    }
    for (final raw in ['', null, 'null', 'undefined', 3]) {
      expect(InAppSignInBrowser.decodeLoose(raw), isNull);
    }
  });
}
