// Software update: where you stand, the one thing to do now, what is in it,
// and the few settings that govern it.

import 'package:flutter/material.dart';
import '../../../services/app_platform.dart';
import '../../../widgets/update/move_sheet.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/update/update_models.dart';
import '../../../services/update/update_service.dart';
import '../../../utils/update_format.dart';
import '../../../widgets/update/update_actions.dart';
import '../../../widgets/update/update_copy.dart';
import '../../../widgets/update/update_view.dart';
import '../../components/m3_buttons.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../settings/m3_setting_rows.dart';
import 'm3_release_notes.dart';
import 'm3_update_hero.dart';
import 'm3_update_parts.dart';

class M3UpdatePage extends StatefulWidget {
  const M3UpdatePage({super.key, this.service, this.now});

  final UpdateService? service;
  final DateTime Function()? now;

  @override
  State<M3UpdatePage> createState() => _M3UpdatePageState();
}

class _M3UpdatePageState extends State<M3UpdatePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  UpdateService? _service;
  UpdateService get service => _service!;
  GlidingProgress? _progress;

  DateTime _clock() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_service == null) {
      _service = widget.service ?? context.read<UpdateService>();
      // Opening the screen is a reason to look, but a recent look is enough.
      service.initialize().then((_) => service.check());
    }
    final progress = _progress ??= GlidingProgress(
      vsync: this,
      source: service,
      read: () => updateProgressOf(service.state),
    );
    progress.reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) service.refreshAfterResume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progress?.dispose();
    super.dispose();
  }

  // The page follows the state; the ring and the figures follow the progress.
  @override
  Widget build(BuildContext context) => UpdateSelector<UpdatePhase>(
        listenable: service,
        select: () => updatePhase(service),
        builder: (context, _, __) => _page(context),
      );

  Widget _page(BuildContext context) {
    final state = service.state;
    final now = _clock();
    final copy = describeUpdate(state, service.installed, now);
    final release = state.release;
    final look = updateLook(state);
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final beta = service.channel == UpdateChannel.beta;
    final skippable = release != null &&
        (state.status == UpdateStatus.available ||
            state.status == UpdateStatus.failed);

    return M3Page(
      title: 'Software update',
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Column(
                  children: [
                    if (service.installed.packageName == AppPlatform.bridge) const MoveEntry(),
                    UpdateAnnouncer(
                      service: service,
                      now: _clock,
                      child: M3UpdateHero(look: look, progress: _progress!),
                    ),
                    const SizedBox(height: 20),
                    M3UpdateHeadline(
                      source: service,
                      words: () => updatePageWords(
                          service.state, service.installed, _clock()),
                    ),
                    const SizedBox(height: 12),
                    M3UpdateJourneySlot(
                      state: state,
                      installed: service.installed,
                      now: now,
                      progress: _progress!,
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: M3Button(
                        label: copy.actionLabel,
                        size: M3ButtonSize.medium,
                        // Nothing to press for, when up to date.
                        variant: copy.action == UpdateAction.cancel ||
                                look == UpdateLook.upToDate
                            ? M3ButtonVariant.tonal
                            : M3ButtonVariant.filled,
                        onPressed: copy.busy || copy.action == UpdateAction.none
                            ? null
                            : () => runUpdateAction(service, copy.action),
                      ),
                    ),
                    // Its room is held, so nothing below moves when it goes.
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: !skippable
                          ? const SizedBox(width: double.infinity)
                          : Center(
                              heightFactor: 1,
                              child: M3Button(
                                label: 'Skip this version',
                                variant: M3ButtonVariant.text,
                                onPressed: () async {
                                  await service.skipThisVersion();
                                  if (context.mounted) {
                                    Navigator.maybePop(context);
                                  }
                                },
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              if (release != null && release.notes.isNotEmpty) ...[
                const M3SectionHeading("What's new"),
                M3ReleaseNotes(notes: release.notes),
                if (release.releaseUrl.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: M3Button(
                        label: 'Release page on GitHub',
                        icon: Icons.open_in_new_rounded,
                        variant: M3ButtonVariant.text,
                        onPressed: () => launchUrl(
                            Uri.parse(release.releaseUrl),
                            mode: LaunchMode.externalApplication),
                      ),
                    ),
                  ),
              ],
              const M3SectionHeading('Settings'),
              M3SettingsGroup(children: [
                M3SettingSwitch(
                  title: 'Check automatically',
                  subtitle:
                      'Looks for updates when you open the app, at most every six hours',
                  value: service.autoCheck,
                  onChanged: service.setAutoCheck,
                ),
                M3SettingSwitch(
                  title: 'Get early builds',
                  subtitle: beta
                      ? 'You receive beta builds before everyone else. They may be rougher'
                      : 'Off. You receive tested releases only',
                  value: beta,
                  onChanged: (v) => service.setChannel(
                      v ? UpdateChannel.beta : UpdateChannel.stable),
                ),
                M3SettingRow(
                  title: 'Installed',
                  subtitle: service.installed.isKnown
                      ? versionLabel(service.installed.versionName,
                          service.installed.versionCode)
                      : 'Unknown',
                ),
              ]),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  'Updates are published on GitHub and downloaded over a secure '
                  'connection. Every download is checked against its SHA-256 '
                  'fingerprint before it can be installed, and Android only '
                  'accepts an update signed by the same key as the app you have.',
                  style: type.baseline.bodySmall!
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
