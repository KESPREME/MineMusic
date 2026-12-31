// lib/widgets/update/update_sheets.dart
//
// The two moments an update speaks up on its own:
//
//   * "Update available"  - once per version, a calm bottom sheet with the
//     picture, the headline, three highlights and the same morphing button as
//     the full screen. Update from here and the sheet becomes the progress.
//   * "What's new"        - the first launch after an update: the notes of the
//     version you are now running, like the screen after a phone's OTA.
//
// Neither is modal in spirit: both dismiss with a swipe, and "Later" costs
// nothing. Skipping a version is one tap and remembered.
//
// This file holds the glass pair; Material You has its own, and
// [ThemedUpdateSheets] picks the one in use.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/update/update_models.dart';
import '../../services/update/update_service.dart';
import '../../theme/amoled_theme.dart';
import '../../theme/app_font.dart';
import '../../utils/update_format.dart';
import '../sheet_safe_area.dart';
import '../themed_extra_screens.dart';
import 'release_notes_view.dart';
import 'update_actions.dart';
import 'update_copy.dart';
import 'update_hero.dart';
import 'update_journey.dart';
import 'update_view.dart';

Future<void> showUpdatePromptSheet(
    BuildContext context, UpdateService service) async {
  // Push in the same turn as the coordinator's navigation check. Waiting on
  // preferences first would let another sheet open between the two.
  final closed = ThemedUpdateSheets.prompt(context, service);
  unawaited(service.markPrompted());
  await closed;
}

Future<void> showWhatsNewSheet(
    BuildContext context, UpdateService service) async {
  // The notes may not be on the phone yet; the sheet opens at once and fills in.
  service.loadWhatsNewNotes();
  await ThemedUpdateSheets.whatsNew(context, service);
  await service.dismissWhatsNew();
}

Future<void> showGlassUpdatePrompt(
        BuildContext context, UpdateService service) =>
    _show(context, _PromptBody(service: service));

Future<void> showGlassWhatsNew(BuildContext context, UpdateService service) =>
    _show(context, _WhatsNewBody(service: service));

Future<void> _show(BuildContext context, Widget body) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) => _SheetFrame(child: body),
    );

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: h * 0.92),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AmoledTheme.surfaceOf(context, const Color(0xFF111113)),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          border: Border(
            top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
          ),
        ),
        child: SheetSafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// What can be read scrolls; what can be pressed stays at the foot. On a screen
/// too short for both, everything scrolls together.
class _SheetLayout extends StatelessWidget {
  const _SheetLayout({required this.content, required this.actions});

  final List<Widget> content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final grown = MediaQuery.textScalerOf(context).scale(16) / 16;
    Widget column(List<Widget> children) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 420 * grown) {
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
            child: column([...content, const SizedBox(height: 16), ...actions]),
          );
        }
        return column([
          Flexible(
            child: Stack(
              children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
                  child: column(content),
                ),
                SheetFootFade(
                    color:
                        AmoledTheme.surfaceOf(context, const Color(0xFF111113))),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: column(actions),
          ),
        ]);
      },
    );
  }
}

class _PromptBody extends StatefulWidget {
  const _PromptBody({required this.service});

  final UpdateService service;

  @override
  State<_PromptBody> createState() => _PromptBodyState();
}

class _PromptBodyState extends State<_PromptBody>
    with SingleTickerProviderStateMixin {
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
    final accent = Theme.of(context).colorScheme.primary;
    final state = service.state;
    final now = DateTime.now();
    final copy = describeUpdate(state, service.installed, now);
    final notes = state.release?.notes ?? ReleaseNotes.empty;
    final lines = updateHighlights(notes);
    final status = state.status;
    final offered = status == UpdateStatus.available;
    final working = state.isBusy;

    // Always the picture, never the release's banner: once "Update now" is
    // pressed, this is the progress.
    final top = Center(
      child: UpdateHero(
        status: status,
        look: updateLook(state),
        progress: state.progress,
        live: _progress,
        tone: copy.tone,
        size: 128,
        accent: accent,
      ),
    );

    return _SheetLayout(
      content: [
        UpdateAnnouncer(service: service, now: DateTime.now, child: top),
        const SizedBox(height: 12),
        UpdateHeadline(
          source: service,
          lines: 3,
          words: () => updatePromptWords(
              service.state, service.installed, DateTime.now()),
        ),
        const SizedBox(height: 8),
        UpdateJourneySlot(
          state: state,
          installed: service.installed,
          now: now,
          progress: _progress,
          accent: accent,
        ),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final line in lines) _highlight(line, accent)],
            ),
          ),
        ],
        Center(
          child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () {
              Navigator.of(context).pop();
              ThemedSoftwareUpdateScreen.open(context);
            },
            child: Text('Details', style: _quiet(accent)),
          ),
        ),
      ],
      actions: [
        UpdateActionButton(
          copy: updatePromptCopy(state, copy),
          onPressed: () => runUpdateAction(service, copy.action),
        ),
        const SizedBox(height: 4),
        SheetFootSwap(
          name: '${working ? 'close' : 'later'}-${offered || status == UpdateStatus.failed}',
          child: Wrap(
            alignment: offered || status == UpdateStatus.failed
                ? WrapAlignment.spaceBetween
                : WrapAlignment.center,
            children: [
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(context).pop();
                },
                child: Text(working ? 'Close' : 'Later',
                    style: _quiet(Colors.white.withValues(alpha: 0.72))),
              ),
              if (offered || status == UpdateStatus.failed)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () async {
                    await service.skipThisVersion();
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: Text('Skip this version',
                      style: _quiet(Colors.white.withValues(alpha: 0.5))),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _highlight(String text, Color accent) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 12),
              child: Container(
                width: 6,
                height: 6,
                decoration:
                    BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
            ),
            Expanded(
              child: ReleaseNoteText(text,
                  maxLines: 2,
                  style: AppFont.style(
                      color: Colors.white.withValues(alpha: 0.86),
                      fontSize: 14.5,
                      height: 1.45),
                  accent: accent),
            ),
          ],
        ),
      );
}

TextStyle _quiet(Color color) => AppFont.style(
      color: color,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
    );

class _WhatsNewBody extends StatelessWidget {
  const _WhatsNewBody({required this.service});

  final UpdateService service;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final r = service.whatsNew;
        final notes = r?.notes ?? ReleaseNotes.empty;
        return _SheetLayout(
          content: [
            const Center(
              child: UpdateHero(
                status: UpdateStatus.ready,
                progress: 1,
                tone: UpdateTone.good,
                size: 112,
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: Text('Mine Music was updated',
                  textAlign: TextAlign.center,
                  style: AppFont.style(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      height: 1.25)),
            ),
            const SizedBox(height: 4),
            Text(
              r == null ? '' : 'Now on version ${versionLabel(r.version, r.build)}',
              textAlign: TextAlign.center,
              style: AppFont.style(
                  color: Colors.white.withValues(alpha: 0.6), fontSize: 14),
            ),
            const SizedBox(height: 20),
            if (notes.isEmpty)
              Text(
                'Fixes and polish. The full notes are on the release page.',
                textAlign: TextAlign.center,
                style: AppFont.style(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 14.5,
                    height: 1.45),
              )
            else
              ReleaseNotesView(notes: notes, accent: accent),
          ],
          actions: [
            UpdateActionButton(
              copy: const UpdateCopy(
                title: '',
                subtitle: '',
                action: UpdateAction.install,
                actionLabel: 'Continue',
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }
}
