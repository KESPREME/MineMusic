// A release's own notes: banner, headline, grouped changes, screenshots. A long
// list shows its first few changes and "Show all" unfolds the rest.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../services/update/update_models.dart';
import '../../../widgets/update/release_notes_view.dart' show ReleaseNoteText;
import '../../../widgets/update/update_view.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../components/m3_track_row.dart' show M3RowPosition, m3RowRadius;
import '../../motion/m3_spring.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';

class M3ReleaseNotes extends StatefulWidget {
  const M3ReleaseNotes({super.key, required this.notes});

  final ReleaseNotes notes;

  @override
  State<M3ReleaseNotes> createState() => _M3ReleaseNotesState();
}

class _M3ReleaseNotesState extends State<M3ReleaseNotes>
    with SingleTickerProviderStateMixin {
  late final M3Spring _open = M3Spring(vsync: this);
  bool _all = false;

  @override
  void didUpdateWidget(M3ReleaseNotes old) {
    super.didUpdateWidget(old);
    if (old.notes != widget.notes) {
      _all = false;
      _open.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  void _toggle() {
    M3Haptics.tap();
    setState(() => _all = !_all);
    final motion = M3Motion.of(context);
    final to = _all ? 1.0 : 0.0;
    motion.reduced
        ? _open.jumpTo(to)
        : _open.animateTo(to, motion.spatialDefault);
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.notes;
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final body = type.baseline.bodyMedium!
        .copyWith(color: scheme.onSurfaceVariant, height: 1.55);
    final folded = foldNotes(notes.sections);
    final blocks = notes.sections.isEmpty
        ? noteBlocks(notes.notesMarkdown, summary: notes.summary)
        : const <({NoteKind kind, String text})>[];
    // How many cards stand, for the corners of the last one.
    final standing = _all
        ? folded.sections.length
        : folded.sections.where((s) => s.shown.isNotEmpty).length;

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
                Semantics(
                  header: true,
                  child: Text(plainNote(notes.title!),
                      style: type.emphasized.titleLarge!
                          .copyWith(color: scheme.onSurface)),
                ),
              if (notes.summary != null && notes.summary!.isNotEmpty) ...[
                const SizedBox(height: 8),
                ReleaseNoteText(notes.summary!,
                    style: type.baseline.bodyLarge!
                        .copyWith(color: scheme.onSurfaceVariant),
                    accent: scheme.primary),
              ],
              // With no grouped changes, the markdown body line by line.
              for (final b in blocks)
                switch (b.kind) {
                  NoteKind.heading => Padding(
                      padding: const EdgeInsets.only(top: 16, bottom: 8),
                      child: Text(plainNote(b.text),
                          style: type.emphasized.titleMedium!
                              .copyWith(color: scheme.onSurface)),
                    ),
                  NoteKind.bullet => _Bullet(b.text, style: body),
                  NoteKind.paragraph => Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ReleaseNoteText(b.text,
                          style: body, accent: scheme.primary),
                    ),
                },
            ],
          ),
        ),
        if (folded.sections.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, s) in folded.sections.indexed)
                  if (s.shown.isEmpty)
                    RevealBelow(
                      t: _open,
                      child: _card(s, i, standing, body),
                    )
                  else
                    _card(s, i, standing, body),
              ],
            ),
          ),
        if (folded.hidden > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Align(
              child: M3Button(
                key: const ValueKey('notes_show_all'),
                label: _all ? 'Show less' : 'Show all (${folded.hidden} more)',
                icon: _all
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                variant: M3ButtonVariant.tonal,
                onPressed: _toggle,
              ),
            ),
          ),
        const SizedBox(height: 16),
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
                final label = plainNote(shot.caption ?? 'Screenshot ${i + 1}');
                return GestureDetector(
                  onTap: () => openM3Dialog<void>(
                    context,
                    builder: (dialog) => M3Dialog(
                      title: label,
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

  Widget _card(FoldedSection s, int i, int count, TextStyle body) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final (IconData icon, Color fill, Color ink) = switch (s.section.icon) {
      'sparkle' => (
          Icons.auto_awesome_rounded,
          scheme.primaryContainer,
          scheme.onPrimaryContainer
        ),
      'improved' => (
          Icons.tune_rounded,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer
        ),
      'fix' => (
          Icons.build_rounded,
          scheme.tertiaryContainer,
          scheme.onTertiaryContainer
        ),
      'perf' => (
          Icons.bolt_rounded,
          scheme.primaryContainer,
          scheme.onPrimaryContainer
        ),
      'design' => (
          Icons.palette_rounded,
          scheme.tertiaryContainer,
          scheme.onTertiaryContainer
        ),
      _ => (
          Icons.notes_rounded,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer
        ),
    };
    final at = i.clamp(0, count > 0 ? count - 1 : 0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: m3RowRadius(M3RowPosition.of(at, count < 1 ? 1 : count)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration:
                          BoxDecoration(color: fill, shape: BoxShape.circle),
                      child: SizedBox.square(
                          dimension: 32,
                          child: Icon(icon, size: 18, color: ink)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(plainNote(s.section.title),
                          style: type.emphasized.titleMedium!
                              .copyWith(color: scheme.onSurface)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (final item in s.shown) _Bullet(item, style: body),
              if (s.folded.isNotEmpty)
                RevealBelow(
                  t: _open,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in s.folded) _Bullet(item, style: body)
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One change: a dot level with the first line, then the words.
class _Bullet extends StatelessWidget {
  const _Bullet(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
                start: 12, end: 16, top: (line - 6) / 2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: scheme.primary, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 6),
            ),
          ),
          Expanded(
              child:
                  ReleaseNoteText(text, style: style, accent: scheme.primary)),
        ],
      ),
    );
  }
}
