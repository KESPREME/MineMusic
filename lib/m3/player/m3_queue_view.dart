import 'package:flutter/material.dart';

/// What plays next. Draws no background, header or playback controls: the
/// player has those.
class M3QueueView extends StatefulWidget {
  const M3QueueView({super.key, this.padding = EdgeInsets.zero});

  /// Kept clear at the ends of the list, such as for the header.
  final EdgeInsets padding;

  @override
  State<M3QueueView> createState() => _M3QueueViewState();
}

class _M3QueueViewState extends State<M3QueueView> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
