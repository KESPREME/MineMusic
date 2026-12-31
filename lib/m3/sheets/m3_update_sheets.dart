// Material You's two update sheets: "Update available", once per version, and
// "What's new", the first launch after an update. Update from the first and it
// becomes the progress.

import 'package:flutter/material.dart';

import '../../core/navigation/root_navigator.dart';
import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../utils/update_format.dart';
import '../../widgets/update/release_notes_view.dart' show ReleaseNoteText;
import '../../widgets/update/update_actions.dart';
import '../../widgets/update/update_copy.dart';
import '../../widgets/update/update_view.dart';
import '../components/m3_buttons.dart';
import '../components/m3_sheet.dart';
import '../pages/more/m3_release_notes.dart';
import '../pages/more/m3_update_hero.dart';
import '../pages/more/m3_update_page.dart';
import '../pages/more/m3_update_parts.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';

Future<void> openM3UpdatePrompt(BuildContext context, UpdateService service) =>
    showM3Sheet<void>(
      context: context,
      label: 'Update available',
      builder: (context, scroll) => _Prompt(service: service, scroll: scroll),
    );

Future<void> openM3WhatsNew(BuildContext context, UpdateService service) =>
    showM3Sheet<void>(
      context: context,
      label: 'What\u2019s new',
      builder: (context, scroll) => _WhatsNew(service: service, scroll: scroll),
    );

/// What can be read scrolls; what can be pressed stays at the foot. On a screen
/// too short for both, everything scrolls together.
class _Layout extends StatelessWidget {
  const _Layout({
    required this.scroll,
    required this.content,
    required this.actions,
  });

  final ScrollController scroll;
  final List<Widget> content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final grown = MediaQuery.textScalerOf(context).scale(16) / 16;
    final ground = Theme.of(context).colorScheme.surfaceContainerLow;
    Widget column(List<Widget> children) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
    final foot = Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: column(actions),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 420 * grown) {
          return SingleChildScrollView(
            controller: scroll,
            child: column([...content, foot]),
          );
        }
        return column([
          Flexible(
            child: Stack(
              children: [
                SingleChildScrollView(
                  controller: scroll,
                  padding: const EdgeInsets.only(bottom: 24),
                  child: column(content),
                ),
                SheetFootFade(color: ground),
              ],
            ),
          ),
          foot,
        ]);
      },
    );
  }
}

Widget _padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: child,
    );

class _Prompt extends StatefulWidget {
  const _Prompt({required this.service, required this.scroll});

  final UpdateService service;
  final ScrollController scroll;

  @override
  State<_Prompt> createState() => _PromptState();
}

class _PromptState extends State<_Prompt> with SingleTickerProviderStateMixin {
  late final GlidingProgress _progress = GlidingProgress(
    vsync: this,
    source: service,
    read: () => updateProgressOf(service.state),
  );

  UpdateService get service => widget.service;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _progress.reduced =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UpdateSelector<UpdatePhase>(
        listenable: service,
        select: () => updatePhase(service),
        builder: (context, _, __) => _body(context),
      );

  Widget _body(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final state = service.state;
    final now = DateTime.now();
    final copy = describeUpdate(state, service.installed, now);
    final notes = state.release?.notes ?? ReleaseNotes.empty;
    final lines = updateHighlights(notes);
    final skippable = state.status == UpdateStatus.available ||
        state.status == UpdateStatus.failed;
    final body =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);

    return _Layout(
      scroll: widget.scroll,
      content: [
        _padded(Center(
          child: UpdateAnnouncer(
            service: service,
            now: DateTime.now,
            child: M3UpdateHero(
                look: updateLook(state), progress: _progress, size: 144),
          ),
        )),
        const SizedBox(height: 12),
        _padded(M3UpdateHeadline(
          source: service,
          lines: 3,
          words: () => updatePromptWords(
              service.state, service.installed, DateTime.now()),
        )),
        const SizedBox(height: 8),
        _padded(M3UpdateJourneySlot(
          state: state,
          installed: service.installed,
          now: now,
          progress: _progress,
        )),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 16),
          _padded(DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(M3Corners.largeIncreased),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                                top: 7, end: 12),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                  color: scheme.primary,
                                  shape: BoxShape.circle),
                              child: const SizedBox.square(dimension: 6),
                            ),
                          ),
                          Expanded(
                            child: ReleaseNoteText(line,
                                maxLines: 2,
                                style: body,
                                accent: scheme.primary),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          )),
        ],
        Center(
          child: M3Button(
            label: 'Details',
            variant: M3ButtonVariant.text,
            onPressed: () {
              Navigator.of(context).pop();
              pushAboveShell<void>(context, M3UpdatePage(service: service));
            },
          ),
        ),
      ],
      actions: [
        M3Button(
          label: updatePromptCopy(state, copy).actionLabel,
          size: M3ButtonSize.medium,
          variant: copy.action == UpdateAction.cancel
              ? M3ButtonVariant.tonal
              : M3ButtonVariant.filled,
          onPressed: copy.busy || copy.action == UpdateAction.none
              ? null
              : () => runUpdateAction(service, copy.action),
        ),
        const SizedBox(height: 4),
        SheetFootSwap(
          name: '${state.isBusy ? 'close' : 'later'}-$skippable',
          child: Wrap(
            alignment:
                skippable ? WrapAlignment.spaceBetween : WrapAlignment.center,
            children: [
              M3Button(
                label: state.isBusy ? 'Close' : 'Later',
                variant: M3ButtonVariant.text,
                onPressed: () => Navigator.of(context).pop(),
              ),
              if (skippable)
                M3Button(
                  label: 'Skip this version',
                  variant: M3ButtonVariant.text,
                  onPressed: () async {
                    await service.skipThisVersion();
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WhatsNew extends StatelessWidget {
  const _WhatsNew({required this.service, required this.scroll});

  final UpdateService service;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final type = M3Type.of(context);
          final r = service.whatsNew;
          final notes = r?.notes ?? ReleaseNotes.empty;
          final quiet = type.baseline.bodyMedium!
              .copyWith(color: scheme.onSurfaceVariant);
          return _Layout(
            scroll: scroll,
            content: [
              const Center(
                child: M3UpdateHero(
                  look: UpdateLook.ready,
                  progress: AlwaysStoppedAnimation<double>(1),
                  size: 128,
                ),
              ),
              const SizedBox(height: 12),
              _padded(Semantics(
                header: true,
                child: Text('Mine Music was updated',
                    textAlign: TextAlign.center,
                    style: type.emphasized.headlineSmall!
                        .copyWith(color: scheme.onSurface)),
              )),
              const SizedBox(height: 4),
              Text(
                r == null
                    ? ''
                    : 'Now on version ${versionLabel(r.version, r.build)}',
                textAlign: TextAlign.center,
                style: quiet,
              ),
              const SizedBox(height: 20),
              if (notes.isEmpty)
                _padded(Text(
                  'Fixes and polish. The full notes are on the release page.',
                  textAlign: TextAlign.center,
                  style: quiet,
                ))
              else
                M3ReleaseNotes(notes: notes),
            ],
            actions: [
              M3Button(
                label: 'Continue',
                size: M3ButtonSize.medium,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          );
        },
      );
}
