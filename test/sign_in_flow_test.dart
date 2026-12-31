import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/sign_in_flow.dart';

final _google = Uri.parse('https://accounts.google.com/v3/signin/identifier');
final _password =
    Uri.parse('https://accounts.google.com/v3/signin/challenge/pwd');
final _music = Uri.parse('https://music.youtube.com/');

void main() {
  late SignInFlow flow;
  setUp(() => flow = SignInFlow());

  SignInStep arrive(Uri url, {bool? loggedIn, bool canSign = false}) {
    flow.started(url);
    return flow.finished(url, loggedIn: loggedIn, canSign: canSign);
  }

  test('Google\'s pages are left alone, whatever cookies there are', () {
    for (final page in [_google, _password]) {
      expect(arrive(page, canSign: true), SignInStep.none);
      expect(flow.stage, SignInStage.google);
      expect(flow.canUse, isFalse);
      expect(flow.showsPanel, isFalse);
      expect(flow.covered, isFalse);
    }
  });

  test('a whole sign-in, page by page', () {
    expect(flow.stage, SignInStage.preparing);
    expect(flow.covered, isTrue);
    arrive(_google);
    arrive(_password);
    flow.started(Uri.parse('https://www.youtube.com/signin?next=x'));
    expect(flow.stage, SignInStage.google);
    flow.started(_music);
    expect(flow.stage, SignInStage.returning);
    expect(flow.covered, isTrue);
    expect(flow.canUse, isFalse);
    flow.finished(_music, loggedIn: true, canSign: true);
    expect(flow.stage, SignInStage.ready);
    expect(flow.canUse, isTrue);
    expect(flow.actionLabel, 'Use this profile');
  });

  test('a signed-out music page is not a profile', () {
    expect(arrive(_music, loggedIn: false), SignInStep.none);
    expect(flow.stage, SignInStage.signedOut);
    expect(flow.canUse, isFalse);
    expect(flow.canRetry, isTrue);
    expect(flow.actionLabel, 'Sign in with Google');
  });

  test('a page that says signed in without a cookie to sign with is not one',
      () {
    arrive(_music, loggedIn: true);
    expect(flow.canUse, isFalse);
    // The cookie comes a moment after the page.
    flow.read(_music, loggedIn: true, canSign: true);
    expect(flow.canUse, isTrue);
  });

  test('and is not waited for without end, nor kept once it is gone', () {
    arrive(_music, loggedIn: true);
    for (var i = 0; i < 3; i++) {
      flow.read(_music, loggedIn: true);
    }
    expect(flow.stage, SignInStage.signedOut);
    expect(flow.covered, isFalse);
    expect(flow.canRetry, isTrue);

    flow.read(_music, loggedIn: true, canSign: true);
    expect(flow.canUse, isTrue);
    for (var i = 0; i < 4; i++) {
      flow.read(_music, loggedIn: true);
    }
    expect(flow.canUse, isFalse);
  });

  test('cookies the page does not know of: read again once, then signed out',
      () {
    expect(arrive(_music, loggedIn: false, canSign: true), SignInStep.reload);
    expect(flow.canUse, isFalse);
    expect(arrive(_music, loggedIn: false, canSign: true), SignInStep.none);
    expect(flow.stage, SignInStage.signedOut);
  });

  test('a page that says nothing is given some looks, then the cookie decides',
      () {
    arrive(_music, canSign: true);
    expect(flow.stage, SignInStage.returning);
    for (var i = 0; i < 3; i++) {
      flow.read(_music, canSign: true);
    }
    expect(flow.stage, SignInStage.ready);
  });

  test('signing out on the page takes the button away', () {
    arrive(_music, loggedIn: true, canSign: true);
    flow.read(_music, loggedIn: false);
    expect(flow.canUse, isFalse);
  });

  test('a browser Google refuses is tried as Chrome once, then said so', () {
    final refusal = Uri.parse(
        'https://accounts.google.com/v3/signin/rejected?rrk=46&flowName=x');
    expect(arrive(refusal), SignInStep.asChrome);
    flow.restart();
    expect(arrive(refusal), SignInStep.none);
    expect(flow.stage, SignInStage.refused);
    expect(flow.canRetry, isTrue);
    expect(flow.hint, contains('WebView'));
  });

  test('no connection: said so, and not taken back by the error page', () {
    flow.started(_google);
    flow.unreachable();
    flow.painted(_google);
    flow.finished(_google);
    expect(flow.stage, SignInStage.unreachable);
    expect(flow.covered, isTrue);
    expect(flow.actionLabel, 'Try again');
    flow.restart();
    arrive(_google);
    expect(flow.stage, SignInStage.google);
  });

  test('while a profile is checked nothing else changes', () {
    arrive(_music, loggedIn: true, canSign: true);
    flow.checking();
    flow.read(_music, loggedIn: false);
    flow.unreachable();
    expect(flow.stage, SignInStage.checking);
    flow.notAccepted('Not that one.');
    expect(flow.hint, 'Not that one.');
    expect(flow.canUse, isTrue);
    // And another look at the same page does not take the reason away.
    flow.read(_music, loggedIn: true, canSign: true);
    expect(flow.hint, 'Not that one.');
  });

  test('only YouTube Music itself counts as its page', () {
    expect(SignInFlow.isMusic(_music), isTrue);
    expect(SignInFlow.isMusic(null), isFalse);
    expect(
        SignInFlow.isMusic(
            Uri.parse('https://accounts.google.com/?continue=music.youtube.com')),
        isFalse);
    expect(SignInFlow.isMusic(Uri.parse('https://music.youtube.com.evil.test')),
        isFalse);
  });

  test('Google is told to go on to YouTube Music by itself', () {
    final url = SignInFlow.signInUri();
    expect(url.host, 'accounts.google.com');
    expect(url.queryParameters.containsKey('prompt'), isFalse);
    // A silent return without a sign-in is what `passive` asks for.
    expect(url.queryParameters.containsKey('passive'), isFalse);
    final next = Uri.parse(url.queryParameters['continue']!);
    expect(next.host, 'www.youtube.com');
    expect(next.path, '/signin');
    expect(next.queryParameters['next'], 'https://music.youtube.com/');
    expect(
        SignInFlow.signInUri(chooseAccount: true).queryParameters['prompt'],
        'select_account');
  });

  test('as Chrome: this phone\'s own line without the web view\'s marks', () {
    expect(
      SignInFlow.asChrome(
          'Mozilla/5.0 (Linux; Android 15; CPH2653 Build/AP3A; wv) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
          'Chrome/131.0.6778.81 Mobile Safari/537.36'),
      'Mozilla/5.0 (Linux; Android 15; CPH2653 Build/AP3A) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.6778.81 Mobile Safari/537.36',
    );
    expect(SignInFlow.asChrome(null), isNull);
    expect(SignInFlow.asChrome('something else'), isNull);
  });
}
