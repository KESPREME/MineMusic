import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../presentation/backup/app_restore_hooks.dart';
import '../../providers/music_provider.dart';

import '../../services/app_platform.dart';
import '../../services/auth_service.dart';
import '../../services/move/app_move.dart';
import '../../services/playback/mine_audio_handler.dart';
import '../../services/update/update_repository.dart';

Future<void> showMoveSheet(BuildContext context, {bool incoming = false}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => _MovePanel(
          mode: incoming ? 'offer' : 'bridge',
          warm: incoming,
          finish: () => Navigator.pop(ctx)),
    );

class MoveEntry extends StatelessWidget {
  const MoveEntry({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.phonelink_outlined),
        title: const Text('Move to the new Mine Music'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showMoveSheet(context),
      );
}

/// Resolve a pending move before starting any player, sign-in or library
/// writers. A normal install never mounts this tree.
Future<void> moveBeforeWelcome(String mode) {
  final ready = Completer<void>();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xff6750a4)),
    darkTheme: ThemeData(
        brightness: Brightness.dark, colorSchemeSeed: const Color(0xffb69df8)),
    home: Scaffold(
        body: SafeArea(
            child: Center(
                child: _MovePanel(
                    mode: mode,
                    finish: () {
                      if (!ready.isCompleted) ready.complete();
                    })))),
  ));
  return ready.future;
}

class _MovePanel extends StatefulWidget {
  const _MovePanel(
      {required this.mode, required this.finish, this.warm = false});
  final String mode;
  final bool warm;
  final VoidCallback finish;
  @override
  State<_MovePanel> createState() => _MovePanelState();
}

class _MovePanelState extends State<_MovePanel> with WidgetsBindingObserver {
  final move = AppMove();
  late String mode = widget.mode;
  bool busy = false, installed = false, prepared = false;
  String? error, step;
  double? progress;
  int? bytes;
  Successor? next;
  bool get source => mode == 'bridge' || mode == 'waiting';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (source) {
      move.channel.setMethodCallHandler((call) async {
        if (call.method == 'retired' && mounted) await _status();
      });
    }
    if (mode == 'bridge') unawaited(_estimate());
    if (mode == 'offer') unawaited(_status());
  }

  @override
  void dispose() {
    if (widget.mode != 'offer') move.channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !busy) unawaited(_status());
  }

  Future<void> _estimate() async {
    try {
      installed = await move.trusted;
      final songs = await move.estimate();
      if (!installed) next = await move.successor();
      if (mounted) {
        setState(() => bytes = songs + 2 * (next?.release.asset?.size ?? 0));
      }
    } catch (_) {
      if (mounted && !busy && bytes == null) {
        setState(() => error =
            'Connect to the internet to check the download size. Your original app still works.');
      }
    }
  }

  Future<void> _status() async {
    try {
      if (source || mode == 'moved') {
        final previouslyInstalled = installed;
        installed = await move.trusted;
        if (prepared && installed) mode = 'waiting';
        if (mode == 'bridge' && !previouslyInstalled && installed) {
          error = null;
          next = null;
          await _estimate();
        }
        if (!installed && (mode == 'moved' || mode == 'waiting')) {
          await move.action('cancel');
          if (mounted) widget.finish();
          return;
        }
        if (await move.moved) {
          prepared = false;
          AuthService().forgetMovedAccounts();
          mode = 'moved';
          await MineAudioHandler.shared?.stop();
        }
      } else if (mode == 'offer' || mode == 'setup') {
        mode = await move.status() == null ? 'setup' : 'offer';
      }
    } catch (_) {
      if (mode == 'offer') mode = 'setup';
    }
    if (mounted) setState(() {});
  }

  void _report(String text, double? fraction) {
    if (mounted) {
      setState(() {
        step = text;
        progress = fraction;
      });
    }
  }

  String _size(int count) => '${(count / 1048576).ceil()} MB';

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      progress = null;
      step = null;
    });
    try {
      await task();
    } on LowSpace catch (e) {
      error =
          'Free up ${_size(e.bytes)} and try again. Your original app still works.';
    } on MovedSignInRefused {
      error =
          'YouTube didn’t accept the sign-in from the original app. Try again, or sign in again there (or sign out) and start the move once more. Your original app still works.';
    } catch (_) {
      error =
          'The move couldn’t finish. Your music is safe in the original app. Check your connection or start the move there again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _start() async {
    if (mode == 'done') {
      await move.action('uninstall');
      return;
    }
    if (mode == 'setup' || mode == 'moved' || mode == 'waiting') {
      await move.action('open');
      return;
    }
    if (mode == 'offer') {
      final music = widget.warm ? context.read<MusicProvider>() : null;
      final hooks = widget.warm ? AppRestoreHooks(context) : null;
      if (music != null && music.currentlyDownloadingTracks.isNotEmpty) {
        error =
            'Wait for your downloads to finish. Your original app still works.';
        return;
      }
      await move.receive(_report, hooks: hooks);
      if (music != null) await music.downloads.loadMetadata();
      mode = 'done';
      return;
    }
    installed = await move.trusted;
    if (bytes == null) {
      await _estimate();
      if (bytes == null) throw const FormatException();
      return;
    }
    if (!installed && !await AppPlatform.canInstall()) {
      await AppPlatform.openInstallSettings();
      error =
          'Allow installs from Mine Music, then come back here. Your original app still works.';
      return;
    }
    final apk = installed
        ? null
        : await move.download(next ?? await move.successor(), _report);
    await MineAudioHandler.shared?.stop();
    await move.prepare(_report);
    prepared = true;
    if (apk != null) {
      if (await AppPlatform.installApk(apk.path) != InstallResult.started) {
        throw const FormatException();
      }
    } else {
      mode = 'waiting';
      await move.action('open');
    }
  }

  Future<void> _leave() async {
    if (mode != 'done' && (prepared || mode == 'waiting')) {
      await move.action('cancel');
    }
    if (mode == 'offer' || mode == 'setup') {
      try {
        await move.later();
      } catch (_) {} // Asked once more, then.
    }
    if (mounted) widget.finish();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (title, body, button) = switch (mode) {
      'done' => (
          'Your music is here',
          'Your library, settings and downloads have been checked. ${move.coversLeft == 0 ? '' : 'Playlist pictures too large to copy: ${move.coversLeft}. You can set them again here. '}You can now remove Mine Music (original). Android will ask you first.',
          'Remove original app'
        ),
      'moved' => (
          'Mine Music has moved',
          'Your music is in the new app. You can safely remove this original copy.',
          'Open Mine Music'
        ),
      'waiting' => (
          'Continue in Mine Music',
          'Open the new app to bring your music over. To keep using this copy, cancel the move.',
          'Open Mine Music'
        ),
      'setup' => (
          'Start in the original app',
          'Open Mine Music (original) and choose Move in Settings → Software Update. Update the original first if you don’t see it.',
          'Open original app'
        ),
      'offer' => (
          'Bring your music over',
          'Copy your library, settings, downloads and YouTube sign-in from Mine Music (original). Music already here stays. Keep both apps installed until the check finishes.',
          'Bring everything over'
        ),
      _ => (
          'Mine Music is moving',
          'Mine Music has a permanent home. Install the new app alongside this one to copy your library, settings, downloaded songs and YouTube sign-in. After the sign-in works there, this copy signs out. You decide when to remove it.',
          installed ? 'Continue the move' : 'Install the new app'
        ),
    };
    final locked = busy ||
        prepared ||
        mode == 'waiting' ||
        mode == 'moved' ||
        mode == 'done';
    return PopScope(
        canPop: !locked && mode == 'bridge',
        child: SafeArea(
          child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(
                            mode == 'done'
                                ? Icons.check_circle_outline
                                : Icons.phonelink_outlined,
                            size: 36,
                            color: theme.colorScheme.primary)),
                    const SizedBox(height: 18),
                    Text(title, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 12),
                    Text(body, style: theme.textTheme.bodyLarge),
                    if (mode == 'bridge' && (bytes != null || error == null))
                      Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(bytes == null
                              ? 'Checking space…'
                              : 'Allow at least ${_size(bytes!)} free for the copies, plus room for Android to install the app.')),
                    const SizedBox(height: 22),
                    if (error != null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(error!,
                              style:
                                  TextStyle(color: theme.colorScheme.error))),
                    if (busy) ...[
                      Text(step ?? 'Checking…', semanticsLabel: step),
                      const SizedBox(height: 12),
                      if (progress != null ||
                          !MediaQuery.disableAnimationsOf(context))
                        LinearProgressIndicator(value: progress),
                    ] else ...[
                      FilledButton(
                          onPressed:
                              mode == 'bridge' && bytes == null && error == null
                                  ? null
                                  : () => _run(_start),
                          child: Text(error == null ? button : 'Retry')),
                      if (mode != 'moved')
                        TextButton(
                            onPressed: () => _run(_leave),
                            child: Text(mode == 'done'
                                ? 'Continue to Mine Music'
                                : locked
                                    ? 'Cancel move'
                                    : 'Not now')),
                    ],
                  ])),
        ));
  }
}
