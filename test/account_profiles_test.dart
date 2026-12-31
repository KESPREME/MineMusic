import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/account_identity_service.dart';
import 'package:music_streaming_app/services/auth_models.dart';

const _own = AccountChannel(name: 'Own', dataSyncId: '1');
const _band = AccountChannel(name: 'Band', pageId: 'p2', dataSyncId: '2');
const _club =
    AccountChannel(name: 'Club', pageId: 'p3', dataSyncId: '3', activeOnWeb: true);

void main() {
  List<String> names(List<AccountChannel> channels, [YouTubeProfile? page]) => [
        for (final p in AccountIdentityService.profilesFrom(channels, page))
          p.name
      ];

  test('the channel chosen on the page comes first, with its name', () {
    expect(
        names([_own, _band, _club],
            const YouTubeProfile(profileId: 'sync_2', name: '', dataSyncId: '2')),
        ['Band', 'Own', 'Club']);
    final byPage = AccountIdentityService.profilesFrom(
        [_own, _band],
        const YouTubeProfile(
            profileId: 'page_p2', name: '', pageId: 'p2', authUser: '01'));
    expect(byPage.first.name, 'Band');
    expect(byPage.first.authUser, '01');
    expect(byPage, hasLength(2));
  });

  test('else the one YouTube marks, else as listed', () {
    expect(names([_own, _band, _club]), ['Club', 'Own', 'Band']);
    expect(names([_own, _band]), ['Own', 'Band']);
  });

  test('a channel only the page knows is kept', () {
    final all = AccountIdentityService.profilesFrom([_own],
        const YouTubeProfile(profileId: 'sync_9', name: '', dataSyncId: '9'));
    expect(all.first.profileId, 'sync_9');
    expect(all, hasLength(2));
  });
}
