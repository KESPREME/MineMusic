// Software update: where you stand, the one thing to do now, what is in it,
// and the few settings that govern it.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/update/release_notes.dart' show plainFromMarkdown;
import '../../../services/update/update_models.dart';
import '../../../services/update/update_service.dart';
import '../../../utils/update_format.dart';
import '../../../widgets/update/release_notes_view.dart' show ReleaseNoteText;
import '../../../widgets/update/update_actions.dart';
import '../../../widgets/update/update_copy.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../components/m3_loading_indicator.dart';
import '../../motion/m3_spring_builder.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../settings/m3_setting_rows.dart';

class M3UpdatePage extends StatefulWidget {
  const M3UpdatePage({super.key, this.service, this.now});

  final UpdateService? service;
  final DateTime Function()? now;

  @override
  State<M3UpdatePage> createState() => _M3UpdatePageState();
}

class _M3UpdatePageState extends State<M3UpdatePage>
    with WidgetsBindingObserver {
  UpdateService? _service;
  UpdateService get service => _service!;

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
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) service.refreshAfterResume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: service,
        builder: (context, _) => _page(context),
      );

  Widget _page(BuildContext context) {
    final state = service.state;
    final now = (widget.now ?? DateTime.now)();
    final copy = describeUpdate(state, service.installed, now);
    final release = state.release;
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final beta = service.channel == UpdateChannel.beta;
    final quiet =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);

    return M3Page(
      title: 'Software update',
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Column(
                  children: [
                    _Hero(status: state.status, progress: state.progress),
                    const SizedBox(height: 24),
                    Semantics(
                      liveRegion: true,
                      child: Text(copy.title,
                          textAlign: TextAlign.center,
                          style: type.emphasized.headlineSmall!
                              .copyWith(color: scheme.onSurface)),
                    ),
                    const SizedBox(height: 8),
                    Text(copy.subtitle,
                        textAlign: TextAlign.center, style: quiet),
                    if (copy.detail != null && copy.detail!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(copy.detail!,
                          textAlign: TextAlign.center, style: quiet),
                    ],
                    const SizedBox(height: 24),
                    M3Button(
                      label: copy.actionLabel,
                      size: M3ButtonSize.medium,
                      variant: copy.action == UpdateAction.cancel
                          ? M3ButtonVariant.tonal
                          : M3ButtonVariant.filled,
                      onPressed:
                          copy.busy || copy.action == UpdateAction.none
                              ? null
                              : () => runUpdateAction(service, copy.action),
                    ),
                    if (release != null &&
                        (state.status == UpdateStatus.available ||
                            state.status == UpdateStatus.failed))
                      M3Button(
                        label: 'Skip this version',
                        variant: M3ButtonVariant.text,
                        onPressed: () async {
                          await service.skipThisVersion();
                          if (context.mounted) Navigator.maybePop(context);
                        },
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

/// The app mark in a ring that is the progress.
class _Hero extends StatelessWidget {
  const _Hero({required this.status, required this.progress});

  final UpdateStatus status;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final busy = status == UpdateStatus.checking ||
        status == UpdateStatus.verifying ||
        status == UpdateStatus.installing;
    final downloading = status == UpdateStatus.downloading;
    return SizedBox.square(
      dimension: 144,
      child: M3SpringBuilder(
        target: downloading ? progress.clamp(0.0, 1.0) : 0,
        spring: (m) => m.effectsDefault,
        builder: (context, value, child) => CustomPaint(
          painter: _Ring(
              value, scheme.surfaceContainerHighest, scheme.primary),
          child: child,
        ),
        child: Center(
          child: busy
              ? const M3LoadingIndicator(contained: true, size: 96)
              : DecoratedBox(
                  decoration: BoxDecoration(
                      color: scheme.primaryContainer, shape: BoxShape.circle),
                  child: SizedBox.square(
                    dimension: 96,
                    child: Icon(
                      switch (status) {
                        UpdateStatus.upToDate => Icons.check_rounded,
                        UpdateStatus.failed => Icons.error_outline_rounded,
                        _ => Icons.system_update_alt_rounded,
                      },
                      size: 48,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.value, this.track, this.color);

  final double value;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    final rect = (Offset.zero & size).deflate(8);
    canvas.drawArc(rect, 0, 6.2832, false, paint..color = track);
    if (value > 0) {
      canvas.drawArc(
          rect, -1.5708, 6.2832 * value, false, paint..color = color);
    }
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.value != value || old.color != color || old.track != track;
}

/// A release's own notes: banner, headline, grouped changes, screenshots.
class M3ReleaseNotes extends StatelessWidget {
  const M3ReleaseNotes({super.key, required this.notes});

  final ReleaseNotes notes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final body =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    Widget text(String line) =>
        ReleaseNoteText(line, style: body, accent: scheme.primary);
    Widget picture(String url, String label, {double? height}) => Semantics(
          image: true,
          label: label,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(M3Corners.largeIncreased),
            child: CachedNetworkImage(
              imageUrl: url,
              height: height,
              width: height == null ? double.infinity : height / 2,
              fit: BoxFit.cover,
              errorWidget: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notes.bannerUrl != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: picture(notes.bannerUrl!, 'Release banner'),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (notes.title != null && notes.title!.isNotEmpty)
                Text(plainFromMarkdown(notes.title!),
                    style: type.emphasized.titleLarge!
                        .copyWith(color: scheme.onSurface)),
              if (notes.summary != null && notes.summary!.isNotEmpty)
                text(notes.summary!),
              // With no grouped changes, the markdown body line by line.
              if (notes.sections.isEmpty)
                for (final line in notes.notesMarkdown.split('\n'))
                  if (line.trim().isNotEmpty) text(line.trim()),
            ],
          ),
        ),
        M3SettingsGroup(children: [
          for (final section in notes.sections)
            M3SettingBlock(
              title: plainFromMarkdown(section.title),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in section.items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('•  ', style: body),
                          Expanded(child: text(item)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ]),
        if (notes.gallery.isNotEmpty)
          SizedBox(
            height: 320,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              itemCount: notes.gallery.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) {
                final shot = notes.gallery[i];
                final label = shot.caption ?? 'Screenshot ${i + 1}';
                return GestureDetector(
                  onTap: () => openM3Dialog<void>(
                    context,
                    builder: (dialog) => M3Dialog(
                      title: plainFromMarkdown(label),
                      content: InteractiveViewer(
                        maxScale: 4,
                        child: CachedNetworkImage(imageUrl: shot.url),
                      ),
                      actions: [
                        M3Button(
                            label: 'Close',
                            onPressed: () => Navigator.pop(dialog)),
                      ],
                    ),
                  ),
                  child: picture(shot.url, label, height: 304),
                );
              },
            ),
          ),
      ],
    );
  }
}
