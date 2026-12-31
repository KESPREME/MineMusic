// A mask that fades nothing is still an offscreen pass, so the player's art
// mask leaves no layer behind once its fade is off, without remounting the art.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/edge_fade_mask.dart';

Shader _fade(Rect bounds) => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.white, Colors.transparent],
    ).createShader(bounds);

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.red, child: SizedBox(width: 80, height: 80));
}

void main() {
  testWidgets('the mask layer is there only while the fade is, and the child stays', (tester) async {
    Future<void> pump(bool faded) => tester.pumpWidget(Center(
          child: RepaintBoundary(
            child: EdgeFadeMask(faded: faded, shaderCallback: _fade, child: const _Probe()),
          ),
        ));
    Iterable<ShaderMaskLayer> masks() => tester.layers.whereType<ShaderMaskLayer>();

    await pump(true);
    expect(masks(), hasLength(1));
    expect(masks().single.blendMode, BlendMode.dstIn);
    final state = tester.state(find.byType(_Probe));

    await pump(false);
    expect(masks(), isEmpty);
    expect(tester.state(find.byType(_Probe)), same(state));

    await pump(true);
    expect(masks(), hasLength(1));
    expect(tester.state(find.byType(_Probe)), same(state));
  });
}
