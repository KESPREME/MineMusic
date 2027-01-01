// lib/presentation/welcome/welcome_screen.dart
//
// A plain stand-in for the welcome's pages, to be replaced. What it shows of the
// contract: start at initialPage, report onPage, wrap in WelcomeBack, call
// onDone.

import 'package:flutter/material.dart';

import 'welcome_gate.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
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
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  late int _page = widget.initialPage.clamp(0, WelcomeScreen.pages - 1);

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
    final last = _page == WelcomeScreen.pages - 1;
    return WelcomeBack(
      onBack: _back,
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Mine Music ${_page + 1} of ${WelcomeScreen.pages}'),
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
