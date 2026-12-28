// Lists what makes the GPU open an offscreen layer (blur, opacity, shader mask,
// clip with a save layer) on each main screen, with the widgets that own it.
//
//   flutter build apk --profile --target=integration_test/layer_probe_test.dart
//   adb install -r build/app/outputs/flutter-apk/app-profile.apk, then open the app
//
// Read it with `adb logcat -s flutter | grep LAYER`.
//
// At each stop it also prints `SHOT <name>` and holds still for a moment, so
// `adb exec-out screencap -p` can take the same pictures before and after a
// change: tool/perf/shot_tour.sh does that.

// ignore_for_file: invalid_use_of_protected_member

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:music_streaming_app/main.dart' as app;
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/widgets/library/library_shelves.dart';
import 'package:music_streaming_app/widgets/themed_nav_bar.dart';
import 'package:provider/provider.dart';

const _framework = <String>{
  'Builder', 'KeyedSubtree', 'RepaintBoundary', 'Padding', 'SizedBox', 'Center', 'Align', //
  'Positioned', 'Stack', 'Column', 'Row', 'Expanded', 'Semantics', 'MouseRegion', 'Listener',
  'RawGestureDetector', 'GestureDetector', 'Transform', 'AnimatedBuilder', 'ListenableBuilder',
  'ConstrainedBox', 'DecoratedBox', 'Container', 'IgnorePointer', 'MediaQuery', 'LayoutBuilder',
};

String? _kind(Layer? l) => switch (l) {
      BackdropFilterLayer() => 'BACKDROP',
      ShaderMaskLayer() => 'SHADERMASK',
      ImageFilterLayer() => 'IMAGEFILTER',
      ColorFilterLayer() => 'COLORFILTER',
      OpacityLayer(alpha: final a) => a == 255 ? 'opacity255' : 'OPACITY($a)',
      ClipRRectLayer(clipBehavior: Clip.antiAliasWithSaveLayer) => 'CLIPSAVE',
      ClipPathLayer(clipBehavior: Clip.antiAliasWithSaveLayer) => 'CLIPSAVE',
      _ => null,
    };

/// The layers really in the scene, in paint order: a hidden tab keeps its old
/// layers, detached, and those cost nothing.
List<Layer> _scene(WidgetTester t) {
  final out = <Layer>[];
  void walk(Layer? l) {
    for (var c = l; c != null; c = c.nextSibling) {
      out.add(c);
      if (c is ContainerLayer) walk(c.firstChild);
    }
  }

  walk(t.binding.renderViews.first.layer);
  return out;
}

void _probe(WidgetTester t, String where) {
  final scene = _scene(t);
  final owner = <Layer, Element>{};
  void walk(Element e) {
    if (e is RenderObjectElement) {
      final l = e.renderObject.layer;
      if (l != null) owner[l] = e;
    }
    e.visitChildren(walk);
  }

  walk(t.binding.rootElement!);
  final counts = <String, int>{};
  final lines = <String>[];
  for (final l in scene) {
    final kind = _kind(l);
    if (kind == null) continue;
    counts[kind] = (counts[kind] ?? 0) + 1;
    // A layer pushed by a custom render object has no element of its own: name
    // the nearest ancestor layer that has one.
    Layer? at = l;
    while (at != null && owner[at] == null) {
      at = at.parent;
    }
    final names = <String>[];
    final e = owner[at];
    if (e != null) {
      names.add('${e.widget.runtimeType}');
      final size = e.renderObject;
      if (size is RenderBox && size.hasSize) {
        names.add('${size.size.width.round()}x${size.size.height.round()}');
      }
      e.visitAncestorElements((a) {
        final n = '${a.widget.runtimeType}';
        if (!n.startsWith('_') && !_framework.contains(n.split('<').first)) names.add(n);
        return names.length < 11;
      });
    }
    lines.add('LAYER $where $kind${identical(at, l) ? '' : ' (inside)'} ${names.join(' < ')}');
  }
  debugPrint('LAYER $where TOTAL $counts of ${scene.length}');
  lines.forEach(debugPrint);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  testWidgets('layers', (t) async {
    Future<void> ms(int n) async {
      final c = Stopwatch()..start();
      while (c.elapsedMilliseconds < n) {
        await t.pump(const Duration(milliseconds: 8));
      }
    }

    app.main();
    for (var i = 0; i < 600 && find.byType(ThemedNavBar).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await ms(6000);
    final music = Provider.of<MusicProvider>(t.element(find.byType(app.MainScreen)), listen: false);
    Future<void> back() async {
      final m = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
      await t.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation', m, (_) {});
      await ms(900);
    }

    // The app's own "Update available" sheet can open at any time after a launch.
    Future<void> dismissUpdateSheet() async {
      final later = find.text('Later').hitTestable();
      if (later.evaluate().isEmpty) return;
      await t.tap(later.first, warnIfMissed: false);
      await ms(900);
    }

    Future<void> stop(String where) async {
      await dismissUpdateSheet();
      _probe(t, where);
      debugPrint('SHOT $where');
      await ms(2200);
    }

    // The app opens on the tab it was left on.
    music.requestTab(0);
    await ms(1200);
    await stop('home-idle');
    const path = '/sdcard/Music/perf_fixture.mp3';
    final tracks = [
      for (var i = 0; i < 12; i++)
        Track(
            id: 'probe_$i',
            trackName: 'Probe $i',
            artistName: 'Probe',
            albumName: 'Probe',
            previewUrl: path,
            source: 'local'),
    ];
    await music.playOfflineTrack(tracks.first, contextList: tracks);
    await ms(3500);
    await music.pauseTrack();
    await ms(800);
    await stop('home-mini');
    final page = find
        .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
        .hitTestable();
    for (var i = 1; i <= 3; i++) {
      if (page.evaluate().isEmpty) break;
      await t.drag(page.first, const Offset(0, -430), warnIfMissed: false);
      await ms(1400);
      await stop('home-scrolled-$i');
    }
    music.requestTab(2);
    await ms(1200);
    await stop('library');
    await dismissUpdateSheet();
    await t.tap(find.text('Liked Songs').hitTestable().first, warnIfMissed: false);
    await ms(150);
    _probe(t, 'push-mid');
    await ms(1300);
    await stop('liked');
    if (page.evaluate().isNotEmpty) {
      await t.drag(page.first, const Offset(0, -300), warnIfMissed: false);
      await ms(900);
      await stop('liked-scrolled');
    }
    await back();
    await t.tap(find.byWidgetPredicate((w) => '${w.runtimeType}' == 'MiniPlayer').hitTestable().first,
        warnIfMissed: false);
    await ms(160);
    _probe(t, 'player-mid');
    await ms(1800);
    await stop('player');
    for (final tab in ['Lyrics tab', 'Queue tab']) {
      await t.tap(
          find.byWidgetPredicate((w) => w is Semantics && w.properties.label == tab).hitTestable().first,
          warnIfMissed: false);
      await ms(1500);
      await stop(tab.split(' ').first);
    }
    await back();
    await back();
    music.requestTab(2);
    await ms(1500);
    final card = find.byType(LibraryArtCard).hitTestable();
    if (card.evaluate().isNotEmpty) {
      await t.longPress(card.first, warnIfMissed: false);
      await ms(1500);
      await stop('options-sheet');
      await back();
    }
    final playlists = find.text('Your Playlists').hitTestable();
    if (playlists.evaluate().isNotEmpty) {
      await t.tap(playlists.first, warnIfMissed: false);
      await ms(1500);
      await stop('playlists');
      await back();
    }
    final search = find.descendant(
        of: find.byType(ThemedNavBar), matching: find.byIcon(Icons.search_rounded));
    if (search.hitTestable().evaluate().isNotEmpty) {
      await t.tap(search.hitTestable().first, warnIfMissed: false);
      await ms(2000);
      await stop('search');
      await back();
    }
    debugPrint('SHOT end');
  });
}
