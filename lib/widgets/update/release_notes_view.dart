// lib/widgets/update/release_notes_view.dart
//
// A release's notes, laid out for a phone: the banner, a headline and a line of
// summary, grouped change lists with a coloured chip per group, and a gallery of
// screenshots you can swipe and tap to enlarge.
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
import 'package:url_launcher/url_launcher.dart';

import '../../services/update/release_notes.dart' show plainFromMarkdown;
import '../../services/update/update_models.dart';
import '../../theme/app_font.dart';
import '../jelly_press.dart';

/// Chip colour and icon for a section's icon key.
({IconData icon, Color color}) releaseSectionStyle(String? key, Color accent) {
  return switch (key) {
    'sparkle' => (icon: Icons.auto_awesome_rounded, color: const Color(0xFFFFD166)),
    'improved' => (icon: Icons.tune_rounded, color: const Color(0xFF7AD7F0)),
    'fix' => (icon: Icons.build_circle_rounded, color: const Color(0xFF7BE0A6)),
    'perf' => (icon: Icons.bolt_rounded, color: const Color(0xFFFFA45B)),
    'design' => (icon: Icons.palette_rounded, color: const Color(0xFFD59BFF)),
    _ => (icon: Icons.circle_notifications_rounded, color: accent),
  };
}

class ReleaseNotesView extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final tone = accent ?? Theme.of(context).colorScheme.primary;
    final sections = maxSections == null
        ? notes.sections
        : notes.sections.take(maxSections!).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showBanner && notes.bannerUrl != null) ...[
          _NetworkPicture(
            url: notes.bannerUrl!,
            aspect: 2,
            radius: 24,
            semanticLabel: 'Release banner',
          ),
          const SizedBox(height: 18),
        ],
        if (notes.title != null && notes.title!.isNotEmpty)
          Text(
            plainFromMarkdown(notes.title!),
            style: AppFont.style(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              height: 1.2,
            ),
          ),
        if (notes.summary != null && notes.summary!.isNotEmpty) ...[
          const SizedBox(height: 6),
          ReleaseNoteText(
            notes.summary!,
            style: AppFont.style(
                color: Colors.white.withValues(alpha: 0.65), fontSize: 14.5, height: 1.4),
            accent: tone,
          ),
        ],
        if (sections.isNotEmpty) const SizedBox(height: 18),
        for (final s in sections) ...[
          _SectionBlock(section: s, accent: tone),
          const SizedBox(height: 14),
        ],
        if (sections.isEmpty && notes.notesMarkdown.trim().isNotEmpty)
          _InlineMarkdown(text: notes.notesMarkdown, accent: tone),
        if (notes.gallery.isNotEmpty) ...[
          const SizedBox(height: 8),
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
}

class _SectionBlock extends StatelessWidget {
  const _SectionBlock({required this.section, required this.accent});

  final ReleaseSection section;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final style = releaseSectionStyle(section.icon, accent);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: style.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(style.icon, size: 16, color: style.color),
              ),
              const SizedBox(width: 10),
              Text(plainFromMarkdown(section.title),
                  style: AppFont.style(
                      color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 10),
          for (final item in section.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 10),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(color: style.color, shape: BoxShape.circle),
                    ),
                  ),
                  Expanded(child: _bodyText(item, style.color)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One line of release-note text with its inline markdown rendered: bold stays
/// bold, links show their text, and every other marker is dropped.
class ReleaseNoteText extends StatefulWidget {
  const ReleaseNoteText(this.text,
      {super.key, required this.style, required this.accent});

  final String text;
  final TextStyle style;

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
    return Text.rich(TextSpan(
      style: widget.style,
      children: inlineSpans(widget.text, widget.accent, _taps),
    ));
  }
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
  List<TapGestureRecognizer> taps,
) {
  // A pathological line is shown as it is rather than scanned.
  if (text.length > 2000) return [TextSpan(text: text)];
  final source = text.replaceFirst(_headingMarks, '');
  final spans = <InlineSpan>[];
  void plain(String s) {
    // A `**` with no partner (a cut-off line) says nothing to a reader.
    final clean = s.replaceAll('**', '');
    if (clean.isNotEmpty) spans.add(TextSpan(text: clean));
  }

  var last = 0;
  for (final m in _inline.allMatches(source)) {
    if (m.start > last) plain(source.substring(last, m.start));
    last = m.end;
    final bold = m[5] ?? m[6];
    final inner = m[7] ?? m[8] ?? m[9];
    if (m[1] != null) {
      spans.add(TextSpan(
        text: m[1],
        style: TextStyle(
          fontFamily: 'monospace',
          backgroundColor: Colors.white.withValues(alpha: 0.1),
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
    } else if (bold != null) {
      spans.add(TextSpan(
        style: const TextStyle(fontWeight: FontWeight.w800),
        children: inlineSpans(bold, accent, taps),
      ));
    } else if (inner != null) {
      spans.addAll(inlineSpans(inner, accent, taps));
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
          height: 1.42),
      accent: accent,
    );

/// The markdown body when a release has no structured sections: paragraphs,
/// `#` headings and bullets, with inline formatting.
class _InlineMarkdown extends StatelessWidget {
  const _InlineMarkdown({required this.text, required this.accent});

  final String text;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trim().replaceFirst(RegExp(r'^>\s*'), '');
      // Rules and code fences are layout markers, not words.
      if (line.isEmpty ||
          RegExp(r'^(```|~~~|(?:[-*_]\s*){3,}$)').hasMatch(line)) {
        continue;
      }
      final h = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(line);
      if (h != null) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Text(plainFromMarkdown(h.group(1)!),
              style: AppFont.style(
                  color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
        ));
        continue;
      }
      final b = RegExp(r'^(?:[-*+]|\d+[.)])\s+(.+)$').firstMatch(line);
      blocks.add(Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: b == null
            ? _bodyText(line, accent)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 10),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                    ),
                  ),
                  Expanded(child: _bodyText(b.group(1)!, accent)),
                ],
              ),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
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
                    Text(plainFromMarkdown(g.caption!),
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
        fadeInDuration: const Duration(milliseconds: 320),
        placeholder: (_, __) => Container(color: Colors.white.withValues(alpha: 0.05)),
        errorWidget: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
    if (aspect != null) img = AspectRatio(aspectRatio: aspect!, child: img);
    return Semantics(image: true, label: semanticLabel, child: img);
  }
}
