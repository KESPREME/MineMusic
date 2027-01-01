// lib/widgets/update/update_coordinator.dart
//
// WHEN THE APP TALKS ABOUT UPDATES BY ITSELF.
//
// Sits above the Navigator, owns the "check on launch" and decides when a sheet
// may appear. Its rules are the polite ones:
//
//   * check once the first frame is out, never during start-up;
//   * what's new (you just updated) comes before update available;
//   * in the bridge app, the first 1.5.0+ start shows only the move sheet (no
//     back-to-back What's new sheet), and later releases offer the move once
//     per release instead of a plain update prompt;
//   * never while one is already being fetched or installed;
//   * never over the full player or another open screen - try again a moment
//     later, a few times, then let it go (Settings will still show the dot);
//   * once per version: markPrompted() is called as the sheet opens.
//
// It adds no UI of its own and never throws: a missing provider (a test, a
// preview) makes it a pass-through.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/navigation/root_navigator.dart';
import '../../providers/music_provider.dart';
import '../../services/app_platform.dart';
import '../../services/move/app_move.dart';
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import 'move_sheet.dart';
import 'update_sheets.dart';

class UpdateCoordinator extends StatefulWidget {
  const UpdateCoordinator({
    super.key,
    required this.child,
    this.hold = false,
    this.service,
    this.move,
    this.settleDelay = const Duration(milliseconds: 2500),
    this.retryDelay = const Duration(seconds: 4),
    this.maxRetries = 6,
  });

  final Widget child;

  /// Say nothing, and look for nothing, for now (the welcome is over the app).
  final bool hold;

  /// The updater; defaults to the one in Provider.
  final UpdateService? service;

  /// Optional move service override for tests.
  final AppMove? move;
  final Duration settleDelay;
  final Duration retryDelay;
  final int maxRetries;

  @override
  State<UpdateCoordinator> createState() => _UpdateCoordinatorState();
}

class _UpdateCoordinatorState extends State<UpdateCoordinator>
    with WidgetsBindingObserver {
  UpdateService? _service;
  Timer? _timer;
  bool _showing = false;
  bool _offerMove = false;
  int _retries = 0;
  bool _started = false;

  AppMove get _move => widget.move ?? AppMove();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted || _started || widget.hold) return;
    _started = true;
    try {
      _service = widget.service ?? context.read<UpdateService>();
    } catch (_) {
      return; // no updater in this tree
    }
    final s = _service!;
    await s.initialize();
    if (s.installed.packageName == AppPlatform.bridge) {
      final prefs = await SharedPreferences.getInstance();
      _offerMove = prefs.getBool('move_offered') != true;
      // On the bridge's initial launch (e.g. just updated from 1.4.0 to 1.5.0),
      // mark What's new as seen so the listener sees only the move sheet rather
      // than two sheets in a row.
      if (_offerMove && s.whatsNew != null) {
        await s.dismissWhatsNew();
      }
    }
    if (!mounted) return;
    s.addListener(_onChanged);
    unawaited(s.check());
    if (s.installed.packageName == AppPlatform.standard) {
      unawaited(_checkIncoming(fromResume: false));
    }
    _schedule(widget.settleDelay);
  }

  @override
  void didUpdateWidget(UpdateCoordinator old) {
    super.didUpdateWidget(old);
    if (!old.hold || widget.hold) return;
    if (!_started) {
      _start();
    } else if (_service != null) {
      _retries = 0;
      _schedule(widget.settleDelay);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final s = _service;
    if (s == null || state != AppLifecycleState.resumed) return;
    // Back from the installer or from "install unknown apps" settings.
    if (s.installed.packageName == AppPlatform.standard) {
      unawaited(_checkIncoming(fromResume: true));
    }
    unawaited(s.refreshAfterResume());
    unawaited(s.check());
  }

  // The original may open a new app whose player is already running.
  Future<void> _checkIncoming({required bool fromResume}) async {
    if (_showing || widget.hold) return;
    try {
      final move = _move;
      final peerOpened = fromResume ? await move.consumePeerOpened() : false;
      if (isMoveIncomingDismissed && !peerOpened) return;
      if (!await move.trusted || await move.status() != 'ready') return;
      final ctx = rootNavigatorKey.currentContext;
      if (!mounted ||
          ctx == null ||
          !ctx.mounted ||
          _showing ||
          _somethingElseIsOpen) {
        return;
      }
      _showing = true;
      try {
        await showMoveSheet(ctx, incoming: true, move: widget.move);
      } finally {
        _showing = false;
      }
    } catch (_) {
      // The original is absent or no longer has an active offer.
    }
  }

  /// A version not yet told about, and nothing already being done with it: a
  /// download the user started must not be announced over.
  static bool _worthPrompting(UpdateService s) =>
      s.shouldPrompt &&
      (s.status == UpdateStatus.available || s.status == UpdateStatus.ready);

  void _onChanged() {
    final s = _service;
    if (s == null) return;
    if (s.whatsNew != null || _worthPrompting(s)) {
      _schedule(widget.retryDelay ~/ 2);
    }
  }

  void _schedule(Duration after) {
    _timer?.cancel();
    _timer = Timer(after, _maybeShow);
  }

  bool get _somethingElseIsOpen {
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return true;
    if (nav.canPop() || (mainNavigatorKey.currentState?.canPop() ?? false)) {
      return true;
    }
    try {
      return context.read<MusicProvider>().isPlayerExpanded;
    } catch (_) {
      return false;
    }
  }

  Future<void> _maybeShow() async {
    final s = _service;
    if (!mounted || s == null || _showing || widget.hold) return;
    final isBridge = s.installed.packageName == AppPlatform.bridge;
    final wantsWhatsNew = s.whatsNew != null && !(isBridge && _offerMove);
    final wantsPrompt = !wantsWhatsNew && _worthPrompting(s);
    if (!wantsWhatsNew && !wantsPrompt && !_offerMove) return;

    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || _somethingElseIsOpen) {
      if (_retries++ < widget.maxRetries) _schedule(widget.retryDelay);
      return;
    }
    _retries = 0;
    _showing = true;
    try {
      if (wantsWhatsNew) {
        await showWhatsNewSheet(ctx, s);
      } else if (isBridge && (_offerMove || wantsPrompt)) {
        // In the bridge app, both the first launch and any newer release (e.g.
        // 1.6.0 after "Not now" on 1.5.0) offer the move once per release.
        var alreadyMoved = false;
        try {
          alreadyMoved = await _move.moved;
        } catch (_) {}
        if (_offerMove) {
          _offerMove = false;
          await (await SharedPreferences.getInstance())
              .setBool('move_offered', true);
        }
        if (s.whatsNew != null) {
          await s.dismissWhatsNew();
        }
        if (wantsPrompt) {
          await s.markPrompted();
        }
        if (!alreadyMoved && ctx.mounted) {
          await showMoveSheet(ctx, move: widget.move);
        }
      } else {
        await showUpdatePromptSheet(ctx, s);
      }
    } finally {
      _showing = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _service?.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
