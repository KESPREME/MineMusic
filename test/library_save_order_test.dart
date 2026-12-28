import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_playback.dart';

/// The library lists are encoded on another isolate before they are written.
/// Two saves must reach the disk in the order they were asked for.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a playlist deleted right after a rename stays deleted', () async {
    mockPlaybackChannels();
    SharedPreferences.setMockInitialValues({
      'userPlaylists': jsonEncode([
        {
          'id': 'big',
          'name': 'Big',
          'imageUrl': '',
          'tracks': [for (var i = 0; i < 20000; i++) song('song$i').toJson()],
        }
      ]),
    });
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    final provider = MusicProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
    addTearDown(provider.dispose);
    expect(provider.userPlaylists, hasLength(1));

    // The rename encodes 20000 songs; the delete, nothing.
    final renamed = provider.renamePlaylist('big', 'Bigger');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final deleted = provider.deletePlaylist('big');
    await Future.wait([renamed, deleted]);
    await Future<void>.delayed(const Duration(seconds: 2));

    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('userPlaylists')!), isEmpty);
  });
}
