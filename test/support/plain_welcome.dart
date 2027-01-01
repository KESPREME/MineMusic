// Pages with nothing but the contract: what the gate is tested with.
import 'package:flutter/material.dart';
import 'package:music_streaming_app/presentation/welcome/welcome_gate.dart';

Widget plainWelcome(
  BuildContext context, {
  required int initialPage,
  required ValueChanged<int> onPage,
  required Future<void> Function({required bool skipped}) onDone,
  required VoidCallback onRevealApp,
}) =>
    PlainWelcome(
      initialPage: initialPage,
      onPage: onPage,
      onDone: onDone,
      onRevealApp: onRevealApp,
    );

class PlainWelcome extends StatefulWidget {
  const PlainWelcome({
    super.key,
    required this.initialPage,
    required this.onPage,
    required this.onDone,
    required this.onRevealApp,
  });

  final int initialPage;
  final ValueChanged<int> onPage;
  final Future<void> Function({required bool skipped}) onDone;
  final VoidCallback onRevealApp;

  static const int pages = 5;

  @override
  State<PlainWelcome> createState() => _PlainState();
}

class _PlainState extends State<PlainWelcome> {
  late int _page = widget.initialPage.clamp(0, PlainWelcome.pages - 1);

  void _go(int page) {
    setState(() => _page = page);
    widget.onPage(page);
  }

  bool _back() {
    if (_page == 0) return false;
    _go(_page - 1);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final last = _page == PlainWelcome.pages - 1;
    return WelcomeBack(
      onBack: _back,
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Mine Music ${_page + 1} of ${PlainWelcome.pages}'),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: last
                    ? () => widget.onDone(skipped: false)
                    : () => _go(_page + 1),
                child: Text(last ? 'Start' : 'Next'),
              ),
              TextButton(
                onPressed: () => widget.onDone(skipped: true),
                child: const Text('Skip'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
