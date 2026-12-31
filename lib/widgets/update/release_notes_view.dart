// lib/widgets/update/release_notes_view.dart
//
// A release's notes, laid out for a phone: the banner, a headline and a line of
// summary, grouped change lists with a coloured chip per group, and a gallery of
// screenshots you can swipe and tap to enlarge. A long list shows its first few
// changes and "Show all" unfolds the rest.
//
// It draws from the STRUCTURED notes (sections, gallery) the updater already
// parsed; only when a release has no sections does it fall back to the markdown
// text. Every string of notes goes through one small inline renderer
// ([ReleaseNoteText]) - not a markdown package, because release notes need
// nothing else.
//
// Images fail soft: a banner or screenshot that does not load simply is not
// there. Nothing on this screen may wait on, or break because of, a picture.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/tokens/motion.dart';
import '../../services/update/release_notes.dart' show plainFromMarkdown;
import '../../services/update/update_models.dart';
import '../../theme/app_font.dart';
import '../jelly_press.dart';
import 'update_view.dart';

/// Chip colour and icon for a section's icon key.
({IconData icon, Color color}) releaseSectionStyle(String? key, Color accent) {
  return switch (key) {
    'sparkle' => (icon: Icons.auto_awesome_rounded, color: const Color(0xFFFFD166)),
    'improved' => (icon: Icons.tune_rounded, color: const Color(0xFF7AD7F0)),
    'fix' => (icon: Icons.build_circle_rounded, color: const Color(0xFF7BE0A6)),
    'perf' => (icon: Icons.bolt_rounded, color: const Color(0xFFFFA45B)),
    'design' => (icon: Icons.palette_rounded, color: const Color(0xFFD59BFF)),
    _ => (icon: Icons.notes_rounded, color: accent),
  };
}

class ReleaseNotesView extends StatefulWidget {
  const ReleaseNotesView({
    super.key,
    required this.notes,
    this.showBanner = true,
    this.accent,
    this.maxSections,
  });

  final ReleaseNotes notes;
  final bool showBanner;
  final Color? accent;

  /// Cut the list for a compact sheet; null shows everything.
  final int? maxSections;

  @override
  State<ReleaseNotesView> createState() => _ReleaseNotesViewState();
}

class _ReleaseNotesViewState extends State<ReleaseNotesView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _open =
      AnimationController(vsync: this, duration: Motion.sheet);
  late final CurvedAnimation _unfold = CurvedAnimation(
      parent: _open, curve: Motion.standard, reverseCurve: Motion.exit);
  bool _all = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _open.duration = Motion.resolve(context, Motion.sheet);
  }

  @override
  void didUpdateWidget(ReleaseNotesView old) {
    super.didUpdateWidget(old);
    if (old.notes != widget.notes) {
      _all = false;
      _open.value = 0;
    }
  }

  @override
  void dispose() {
    _unfold.dispose();
    _open.dispose();
    super.dispose();
  }

  void _toggle() {
    HapticFeedback.selectionClick();
    setState(() => _all = !_all);
    _all ? _open.forward() : _open.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.notes;
    final tone = widget.accent ?? Theme.of(context).colorScheme.primary;
    final folded = foldNotes(widget.maxSections == null
        ? notes.sections
        : notes.sections.take(widget.maxSections!).toList());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showBanner && notes.bannerUrl != null) ...[
          _NetworkPicture(
            url: notes.bannerUrl!,
            aspect: 2,
            radius: 24,
            semanticLabel: 'Release banner',
          ),
          const SizedBox(height: 20),
        ],
        if (notes.title != null && notes.title!.isNotEmpty)
          Semantics(
            header: true,
            child: Text(
              plainNote(notes.title!),
              style: AppFont.style(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                height: 1.25,
              ),
            ),
          ),
        if (notes.summary != null && notes.summary!.isNotEmpty) ...[
          const SizedBox(height: 8),
          ReleaseNoteText(
            notes.summary!,
            style: AppFont.style(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 15,
                height: 1.5),
            accent: tone,
          ),
        ],
        if (folded.sections.isNotEmpty) const SizedBox(height: 20),
        for (final s in folded.sections)
          if (s.shown.isEmpty)
            RevealBelow(t: _unfold, child: _card(s, tone))
          else
            _card(s, tone),
        if (folded.hidden > 0)
          TextButton.icon(
            key: const ValueKey('notes_show_all'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: tone,
            ),
            onPressed: _toggle,
            icon: Icon(_all
                ? Icons.expand_less_rounded
                : Icons.expand_more_rounded),
            label: Text(
              _all ? 'Show less' : 'Show all (${folded.hidden} more)',
              style: AppFont.style(
                  color: tone, fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        if (notes.sections.isEmpty && notes.notesMarkdown.trim().isNotEmpty)
          _PlainBody(
              text: notes.notesMarkdown, summary: notes.summary, accent: tone),
        if (notes.gallery.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('SCREENSHOTS',
              style: AppFont.style(
                  color: tone.withValues(alpha: 0.9),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6)),
          const SizedBox(height: 12),
          _Gallery(images: notes.gallery),
        ],
      ],
    );
  }

  Widget _card(FoldedSection s, Color accent) {
    final style = releaseSectionStyle(s.section.icon, accent);
    Widget line(String item) => _Bullet(item, color: style.color);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: style.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(style.icon, size: 16, color: style.color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(plainNote(s.section.title),
                      style: AppFont.style(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final item in s.shown) line(item),
          if (s.folded.isNotEmpty)
            RevealBelow(
              t: _unfold,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final item in s.folded) line(item)],
              ),
            ),
        ],
      ),
    );
  }
}

/// One change: a dot level with the first line, then the words.
class _Bullet extends StatelessWidget {
  const _Bullet(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final line = MediaQuery.textScalerOf(context).scale(14.5) * 1.5;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: (line - 6) / 2, right: 12),
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
          Expanded(child: _bodyText(text, color)),
        ],
      ),
    );
  }
}

/// One line of release-note text with its inline markdown rendered: bold stays
/// bold, links show their text, and every other marker is dropped.
class ReleaseNoteText extends StatefulWidget {
  const ReleaseNoteText(this.text,
      {super.key, required this.style, required this.accent, this.maxLines});

  final String text;
  final TextStyle style;

  /// Longer text ends in an ellipsis.
  final int? maxLines;

  /// The colour of links.
  final Color accent;

  @override
  State<ReleaseNoteText> createState() => _ReleaseNoteTextState();
}

class _ReleaseNoteTextState extends State<ReleaseNoteText> {
  final List<TapGestureRecognizer> _taps = [];

  void _disposeTaps() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _disposeTaps();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeTaps();
    return Text.rich(
      TextSpan(
        style: widget.style,
        children: inlineSpans(widget.text, widget.accent, _taps,
            bold: _bold(widget.style)),
      ),
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

const TextStyle _w800 = TextStyle(fontWeight: FontWeight.w800);

/// Bold for text in [style]. A variable face keeps its own weight axis, which
/// would otherwise be inherited unchanged.
TextStyle _bold(TextStyle style) {
  final axes = style.fontVariations;
  if (axes == null || axes.isEmpty) return _w800;
  return TextStyle(
    fontWeight: FontWeight.w700,
    fontVariations: [
      for (final v in axes)
        v.axis == 'wght' ? const FontVariation('wght', 700) : v,
    ],
  );
}

/// Code, image, link, autolink, HTML tag, bold, strike, italic - in that order.
/// Emphasis needs a non-space on both inner sides, and underscores must not
/// touch a word, so `5 * 3` and `snake_case` are left alone.
final RegExp _inline = RegExp(
  r'`([^`\n]+)`'
  r'|!\[[^\]\n]*\]\([^)\n]*\)'
  r'|\[([^\]\n]*)\]\(([^)\n]*)\)'
  r'|<(https?://[^>\s]+)>'
  r'|</?[a-zA-Z][^>\n]*>'
  r'|\*\*(?=\S)(.+?)(?<=\S)\*\*'
  r'|(?<![A-Za-z0-9_])__(?=\S)(.+?)(?<=\S)__(?![A-Za-z0-9_])'
  r'|~~(.+?)~~'
  r'|\*(?=[^\s*])([^*\n]*?[^\s*])\*'
  r'|(?<![A-Za-z0-9_])_(?=[^\s_])([^_\n]*?[^\s_])_(?![A-Za-z0-9_])',
);

final RegExp _headingMarks = RegExp(r'^\s{0,3}#{1,6}\s+');

/// Spans for the inline markdown in [text]. Link taps are registered in [taps]
/// so the caller can dispose them.
List<InlineSpan> inlineSpans(
  String text,
  Color accent,
  List<TapGestureRecognizer> taps, {
  TextStyle bold = _w800,
}) {
  // A pathological line is shown as it is rather than scanned.
  if (text.length > 2000) return [TextSpan(text: stripStrayStars(text))];
  final source = text.replaceFirst(_headingMarks, '');
  final spans = <InlineSpan>[];
  void plain(String s) {
    // An asterisk with no partner (a cut-off line) says nothing to a reader.
    final clean = stripStrayStars(s);
    if (clean.isNotEmpty) spans.add(TextSpan(text: clean));
  }

  var last = 0;
  for (final m in _inline.allMatches(source)) {
    if (m.start > last) plain(source.substring(last, m.start));
    last = m.end;
    final strong = m[5] ?? m[6];
    final inner = m[7] ?? m[8] ?? m[9];
    if (m[1] != null) {
      spans.add(TextSpan(
        text: m[1],
        style: TextStyle(
          fontFamily: 'monospace',
          backgroundColor: accent.withValues(alpha: 0.14),
        ),
      ));
    } else if (m[2] != null) {
      final url = Uri.tryParse(m[3]!.trim());
      TapGestureRecognizer? tap;
      if (url != null && (url.isScheme('http') || url.isScheme('https'))) {
        tap = TapGestureRecognizer()
          ..onTap =
              () => launchUrl(url, mode: LaunchMode.externalApplication);
        taps.add(tap);
      }
      spans.add(TextSpan(
        text: plainFromMarkdown(m[2]!),
        style: tap == null
            ? null
            : TextStyle(color: accent, decoration: TextDecoration.underline),
        recognizer: tap,
      ));
    } else if (m[4] != null) {
      plain(m[4]!);
    } else if (strong != null) {
      spans.add(TextSpan(
        style: bold,
        children: inlineSpans(strong, accent, taps, bold: bold),
      ));
    } else if (inner != null) {
      spans.addAll(inlineSpans(inner, accent, taps, bold: bold));
    }
  }
  if (last < source.length) plain(source.substring(last));
  return spans;
}

/// A line of the notes body.
Widget _bodyText(String text, Color accent) => ReleaseNoteText(
      text,
      style: AppFont.style(
          color: Colors.white.withValues(alpha: 0.86),
          fontSize: 14.5,
          height: 1.5),
      accent: accent,
    );

/// The markdown body when a release has no structured sections: paragraphs,
/// headings and bullets, with inline formatting.
class _PlainBody extends StatelessWidget {
  const _PlainBody({required this.text, required this.accent, this.summary});

  final String text;
  final String? summary;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final blocks = noteBlocks(text, summary: summary);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final b in blocks)
            switch (b.kind) {
              NoteKind.heading => Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 10),
                  child: Text(plainNote(b.text),
                      style: AppFont.style(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ),
              NoteKind.bullet => _Bullet(b.text, color: accent),
              NoteKind.paragraph => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _bodyText(b.text, accent),
                ),
            },
        ],
      ),
    );
  }
}

class _Gallery extends StatelessWidget {
  const _Gallery({required this.images});

  final List<ReleaseGalleryImage> images;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 330,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: images.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final g = images[i];
          return JellyPress(
            borderRadius: 22,
            haptic: JellyHaptic.selection,
            onTap: () => _enlarge(context, g),
            child: SizedBox(
              width: 158,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _NetworkPicture(
                      url: g.url,
                      aspect: null,
                      radius: 22,
                      semanticLabel: g.caption ?? 'Screenshot ${i + 1}',
                    ),
                  ),
                  if (g.caption != null && g.caption!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(plainNote(g.caption!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppFont.style(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _enlarge(BuildContext context, ReleaseGalleryImage g) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (context) => GestureDetector(
        onTap: () => Navigator.pop(context),
        child: Center(
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _NetworkPicture(
                url: g.url,
                aspect: null,
                radius: 18,
                fit: BoxFit.contain,
                semanticLabel: g.caption ?? 'Screenshot',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An image that fades in, shows a quiet placeholder, and disappears if it fails.
class _NetworkPicture extends StatelessWidget {
  const _NetworkPicture({
    required this.url,
    required this.radius,
    this.aspect,
    this.fit = BoxFit.cover,
    this.semanticLabel,
  });

  final String url;
  final double radius;
  final double? aspect;
  final BoxFit fit;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    Widget img = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        fadeInDuration: Motion.resolve(context, Motion.emphasized),
        placeholder: (_, __) => Container(color: Colors.white.withValues(alpha: 0.05)),
        errorWidget: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
    if (aspect != null) img = AspectRatio(aspectRatio: aspect!, child: img);
    return Semantics(image: true, label: semanticLabel, child: img);
  }
}
