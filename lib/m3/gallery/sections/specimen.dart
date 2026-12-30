import 'package:flutter/material.dart';

/// One named example in a gallery section.
class Specimen extends StatelessWidget {
  const Specimen(this.name, this.child, {super.key});

  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: Theme.of(context).textTheme.labelLarge),
            child,
          ],
        ),
      );
}
