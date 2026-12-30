import 'package:flutter/material.dart';

import '../../models/track.dart';

/// What the open player shows above its controls.
enum M3PlayerView { song, lyrics, queue }

/// The open player. Lives in the player's own navigator.
class M3PlayerScreen extends StatefulWidget {
  const M3PlayerScreen({super.key, required this.track, this.onMinimize});

  final Track track;
  final VoidCallback? onMinimize;

  @override
  State<M3PlayerScreen> createState() => _M3PlayerScreenState();
}

class _M3PlayerScreenState extends State<M3PlayerScreen> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
