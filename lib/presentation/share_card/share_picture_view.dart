// The state behind a "preview, then share" screen: draws the picture once and
// hands what there is to the theme's own layout.

import 'dart:typed_data';

import 'package:flutter/widgets.dart';

typedef SharePictureBuilder = Widget Function(
    BuildContext context, Uint8List? png, bool failed, VoidCallback retry);

class SharePictureView extends StatefulWidget {
  const SharePictureView(
      {super.key, required this.render, required this.builder, this.version});

  final Future<Uint8List> Function() render;

  /// Another one draws the picture again; the last stays until it is there.
  final Object? version;
  final SharePictureBuilder builder;

  @override
  State<SharePictureView> createState() => _SharePictureViewState();
}

class _SharePictureViewState extends State<SharePictureView> {
  Uint8List? _png;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void didUpdateWidget(SharePictureView old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) {
      _failed = false;
      _draw();
    }
  }

  Future<void> _draw() async {
    final version = widget.version;
    bool wanted() => mounted && widget.version == version;
    try {
      final png = await widget.render();
      if (wanted()) setState(() => _png = png);
    } catch (e) {
      debugPrint('SharePictureView: render failed: $e');
      if (wanted()) setState(() => _failed = true);
    }
  }

  void _retry() {
    setState(() => _failed = false);
    _draw();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _png, _failed, _retry);
}
