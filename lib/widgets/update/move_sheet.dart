import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../presentation/backup/app_restore_hooks.dart';
import '../../providers/music_provider.dart';

import '../../services/app_platform.dart';
import '../../services/auth_service.dart';
import '../../services/move/app_move.dart';
import '../../services/playback/mine_audio_handler.dart';
import '../../services/update/update_repository.dart';
import '../../theme/app_font.dart';
import '../../theme/glass_theme.dart';
import '../../utils/update_format.dart';

bool _autoStartedReceiveInProcess = false;
bool _incomingDismissedInProcess = false;

/// Whether the listener dismissed an incoming move sheet ("Not now") in this
/// app process. Used by [UpdateCoordinator] so startup and routine resumes do
/// not reopen the sheet unless the original app explicitly taps Open Mine Music.
bool get isMoveIncomingDismissed => _incomingDismissedInProcess;

@visibleForTesting
void resetMoveSessionForTest() {
  _autoStartedReceiveInProcess = false;
  _incomingDismissedInProcess = false;
}

Future<void> showMoveSheet(
  BuildContext context, {
  bool incoming = false,
  AppMove? move,
}) =>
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
          move: move,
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
Future<void> moveBeforeWelcome(String mode, {AppMove? move}) {
  final ready = Completer<void>();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AccentColors.peach,
        brightness: Brightness.light,
      ),
      textTheme: AppFont.textTheme(ThemeData.light(useMaterial3: true).textTheme),
    ),
    darkTheme: GlassTheme.build(
      AccentColors.peach,
      textTheme: AppFont.textTheme(ThemeData.dark(useMaterial3: true).textTheme),
    ),
    home: Scaffold(
        body: SafeArea(
            child: Center(
                child: _MovePanel(
                    mode: mode,
                    move: move,
                    finish: () {
                      if (!ready.isCompleted) ready.complete();
                    })))),
  ));
  return ready.future;
}

/// Testable panel widget for move flows.
@visibleForTesting
Widget buildMovePanelForTest({
  required String mode,
  required VoidCallback finish,
  bool warm = false,
  AppMove? move,
}) =>
    _MovePanel(mode: mode, finish: finish, warm: warm, move: move);

class _MovePanel extends StatefulWidget {
  const _MovePanel({
    required this.mode,
    required this.finish,
    this.warm = false,
    this.move,
  });
  final String mode;
  final bool warm;
  final VoidCallback finish;
  final AppMove? move;
  @override
  State<_MovePanel> createState() => _MovePanelState();
}

class _MovePanelState extends State<_MovePanel> with WidgetsBindingObserver {
  late final AppMove move = widget.move ?? AppMove();
  late String mode = widget.mode;
  bool busy = false, installed = false, prepared = false;
  bool _awaitingPermission = false;
  bool _autoOpenedPeer = false;
  String? error, hint, step;
  double? progress;
  int? bytes;
  int? freeSpace;
  int? downloadSize;
  Successor? next;
  bool get source => mode == 'bridge' || mode == 'waiting';

  bool get _spaceShort =>
      freeSpace != null && bytes != null && freeSpace! < bytes!;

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
    if (mode == 'waiting') {
      prepared = true;
      unawaited(_status());
    }
  }

  @override
  void dispose() {
    if (widget.mode != 'offer') move.channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !busy) {
      unawaited(_onResumed());
    }
  }

  Future<void> _onResumed() async {
    if (_awaitingPermission) {
      final allowed = await move.canInstall();
      if (!mounted) return;
      if (allowed) {
        setState(() {
          _awaitingPermission = false;
          hint = null;
          error = null;
        });
        unawaited(_run(_start));
        return;
      }
      // Still not allowed: stay on the sheet with a neutral hint, no red error.
      setState(() {
        hint =
            'Allow installs from Mine Music in Settings, then come back here.';
        error = null;
      });
      return;
    }
    await _status();
  }

  Future<void> _estimate() async {
    try {
      installed = await move.trusted;
      final songs = await move.estimate();
      if (!installed) {
        next = await move.successor();
        downloadSize = next?.release.asset?.size;
      } else {
        downloadSize = null;
      }
      freeSpace = await move.freeBytes();
      if (mounted) {
        setState(() {
          bytes = songs + 2 * (downloadSize ?? 0);
          error = null;
        });
      }
    } catch (_) {
      if (mounted && !busy && bytes == null) {
        setState(() => error =
            'Connect to the internet to check the update. Your original app still works.');
      }
    }
  }

  bool get _hasActiveDownloads {
    if (!widget.warm) return false;
    try {
      return context.read<MusicProvider>().currentlyDownloadingTracks.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool get _isInteractiveForeground {
    final life = WidgetsBinding.instance.lifecycleState;
    return life == null || life != AppLifecycleState.detached;
  }

  Future<void> _status() async {
    var shouldAutoStartReceive = false;
    try {
      if (source || mode == 'moved') {
        final previouslyInstalled = installed;
        installed = await move.trusted;
        if (await move.moved) {
          prepared = false;
          AuthService().forgetMovedAccounts();
          mode = 'moved';
          unawaited(move.clearDownloads());
          await MineAudioHandler.shared?.stop();
        } else if (prepared && installed) {
          mode = 'waiting';
          error = null;
          hint = null;
          if (!_autoOpenedPeer) {
            _autoOpenedPeer = true;
            if (mounted) setState(() {});
            try {
              await move.action('open');
            } catch (_) {} // The Open Mine Music button stays as fallback.
            return;
          }
        } else if (mode == 'bridge' && !previouslyInstalled && installed) {
          error = null;
          hint = null;
          next = null;
          await _estimate();
        } else if (!installed && (mode == 'moved' || mode == 'waiting')) {
          await move.action('cancel');
          if (mounted) widget.finish();
          return;
        }
      } else if (mode == 'done') {
        if (!await move.trusted) {
          if (mounted) widget.finish();
          return;
        }
      } else if (mode == 'offer' || mode == 'setup') {
        final st = await move.status();
        if (st == null) {
          mode = 'setup';
        } else {
          mode = 'offer';
          if (st == 'ready' &&
              !_autoStartedReceiveInProcess &&
              !busy &&
              error == null &&
              _isInteractiveForeground) {
            if (_hasActiveDownloads) {
              hint =
                  'Wait for your downloads to finish, then tap to bring your music over.';
            } else {
              _autoStartedReceiveInProcess = true;
              shouldAutoStartReceive = true;
            }
          }
        }
      }
    } catch (_) {
      if (mode == 'offer') mode = 'setup';
    }
    if (mounted) setState(() {});
    if (shouldAutoStartReceive && mounted) {
      unawaited(_run(_start));
    }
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
      hint = null;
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
      MusicProvider? music;
      if (widget.warm) {
        try {
          music = context.read<MusicProvider>();
        } catch (_) {}
      }
      final hooks = widget.warm && music != null ? AppRestoreHooks(context) : null;
      if (music != null && music.currentlyDownloadingTracks.isNotEmpty) {
        error =
            'Wait for your downloads to finish. Your original app still works.';
        return;
      }
      await move.receive(_report, hooks: hooks, mergeOnly: widget.warm);
      if (music != null) await music.downloads.loadMetadata();
      mode = 'done';
      return;
    }
    installed = await move.trusted;
    if (bytes == null) {
      await _estimate();
      if (bytes == null) throw const FormatException();
    }
    if (!installed && !await move.canInstall()) {
      _awaitingPermission = true;
      hint =
          'Allow installs from Mine Music in Settings, then come back here.';
      await move.openInstallSettings();
      return;
    }
    File? apk;
    if (!installed) {
      final candidate = next ?? await move.successor();
      next = candidate;
      // Re-verifies SHA-256 and package/cert inside move.download; reuses any
      // already-verified APK in cache/updates/move with zero network transfer.
      apk = await move.download(candidate, _report);
    }
    await MineAudioHandler.shared?.stop();
    await move.prepare(_report);
    prepared = true;
    if (apk != null) {
      final res = await move.installApk(apk.path);
      if (res == InstallResult.needsPermission) {
        _awaitingPermission = true;
        hint =
            'Allow installs from Mine Music in Settings, then come back here.';
        return;
      }
      if (res != InstallResult.started) {
        throw const FormatException();
      }
    } else {
      mode = 'waiting';
      _autoOpenedPeer = true;
      await move.action('open');
    }
  }

  Future<void> _leave() async {
    _awaitingPermission = false;
    hint = null;
    if (mode != 'done' && (prepared || mode == 'waiting')) {
      await move.action('cancel');
      prepared = false;
    }
    if (mode == 'offer' || mode == 'setup') {
      _incomingDismissedInProcess = true;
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
          'Copying your library, settings, downloads and YouTube sign-in from Mine Music (original). Music already here stays.',
          'Bring everything over'
        ),
      _ => (
          'Mine Music is moving',
          installed
              ? 'The new Mine Music is installed. Continue to copy your library, playlists, settings, downloads and YouTube sign-in across. This copy signs out once the new one works. You choose when to remove it.'
              : 'One more quick install puts Mine Music in its permanent home. Your library, playlists, settings, downloads and YouTube sign-in copy straight across. This copy signs out once the new one works. You choose when to remove it.',
          installed ? 'Continue the move' : 'Install the new app'
        ),
    };
    final locked =
        busy || mode == 'waiting' || mode == 'moved' || mode == 'done';
    final versionLabel = next?.release.version;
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
                    if (mode == 'bridge' && !installed && downloadSize != null && downloadSize! > 0)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            versionLabel != null
                                ? 'Mine Music $versionLabel · ${formatBytes(downloadSize!)}'
                                : formatBytes(downloadSize!),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          )),
                    if (mode == 'bridge' && _spaceShort)
                      Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            'Free up about ${_size(bytes!)} to move everything.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          )),
                    const SizedBox(height: 22),
                    if (hint != null && error == null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(hint!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ))),
                    if (error != null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(error!,
                              style:
                                  TextStyle(color: theme.colorScheme.error))),
                    if (busy) ...[
                      Text(step ?? 'Preparing…', semanticsLabel: step),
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
                                : mode == 'waiting'
                                    ? 'Cancel move'
                                    : 'Not now')),
                    ],
                  ])),
        ));
  }
}
