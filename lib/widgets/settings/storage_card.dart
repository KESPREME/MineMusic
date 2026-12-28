// lib/widgets/settings/storage_card.dart
//
// What the app keeps on the phone, as one bar: downloads, cached images, other
// cache. Measured after the page has settled, off the UI isolate.

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../services/storage_usage.dart';
import '../../theme/app_font.dart';
import 'settings_style.dart';

/// The last measurement, shared by the bar and Clear cache.
class StorageMeter extends ChangeNotifier {
  StorageMeter._();

  static final StorageMeter instance = StorageMeter._();

  /// Stands in for the real walk in tests.
  @visibleForTesting
  static Future<StorageUsage> Function()? debugMeasure;

  StorageUsage? get usage => _usage;
  StorageUsage? _usage;
  Future<void>? _running;

  Future<void> refresh() =>
      _running ??= _measure().whenComplete(() => _running = null);

  Future<void> _measure() async {
    try {
      final measure = debugMeasure;
      final next = measure != null
          ? await measure()
          : await measureStorage(await appStoragePaths());
      if (next == _usage) return;
      _usage = next;
      notifyListeners();
    } catch (e) {
      debugPrint('Storage measurement failed: $e');
    }
  }

  @visibleForTesting
  void debugReset() {
    _usage = null;
    _running = null;
  }
}

class StorageCard extends StatefulWidget {
  const StorageCard({super.key});

  @override
  State<StorageCard> createState() => _StorageCardState();
}

class _StorageCardState extends State<StorageCard> {
  Animation<double>? _route;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final route = ModalRoute.of(context)?.animation;
    if (route == null || route.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    } else {
      _route = route..addStatusListener(_settled);
    }
  }

  void _settled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _route?.removeStatusListener(_settled);
    _route = null;
    _measure();
  }

  void _measure() {
    if (mounted) StorageMeter.instance.refresh();
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_settled);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      child: ListenableBuilder(
        listenable: StorageMeter.instance,
        builder: (context, _) {
          final usage = StorageMeter.instance.usage;
          final parts = <(String, int, Color)>[
            ('Downloads', usage?.downloads ?? 0, accent),
            (
              'Cached images',
              usage?.images ?? 0,
              Color.lerp(accent, const Color(0xFF6E8BFF), 0.75)!
            ),
            ('Other cache', usage?.other ?? 0, const Color(0x80FFFFFF)),
          ];
          final total = usage?.total ?? 0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                label: usage == null
                    ? 'Measuring storage'
                    : '${formatStorage(total)} used by Mine Music',
                excludeSemantics: true,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  children: [
                    Text(
                      usage == null ? 'Measuring…' : formatStorage(total),
                      style: AppFont.style(
                        color: Colors.white,
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1,
                        height: 1.2,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (usage != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Text('used by Mine Music',
                            style: SettingsStyle.detail()),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: RepaintBoundary(
                  child: TweenAnimationBuilder<Offset>(
                    // The downloads and images shares; the rest is the other.
                    tween: Tween<Offset>(
                      end: total == 0
                          ? Offset.zero
                          : Offset(parts[0].$2 / total, parts[1].$2 / total),
                    ),
                    duration: Motion.resolve(context, Motion.sheet),
                    curve: Motion.standard,
                    builder: (context, share, _) => CustomPaint(
                      size: const Size(double.infinity, 14),
                      painter: _BarPainter(
                        share: share,
                        filled: total > 0,
                        colours: [for (final p in parts) p.$3],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final p in parts)
                MergeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                              color: p.$3, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(p.$1, style: SettingsStyle.detail())),
                        const SizedBox(width: 8),
                        Text(
                          usage == null ? '' : formatStorage(p.$2),
                          style: SettingsStyle.trailing().copyWith(
                              fontSize: 13, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(
      {required this.share, required this.filled, required this.colours});

  final Offset share;
  final bool filled;
  final List<Color> colours;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(size.height / 2));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRRect(shape, Paint()..color = const Color(0x17FFFFFF));
    if (filled) {
      final ends = [share.dx, share.dx + share.dy, 1.0];
      var from = 0.0;
      for (var i = 0; i < ends.length; i++) {
        final to = ends[i].clamp(0.0, 1.0) * size.width;
        // A part that exists is never thinner than a visible sliver.
        final width = to - from;
        if (width > 0.01) {
          canvas.drawRect(
            Rect.fromLTWH(from, 0, width < 3 ? 3 : width, size.height),
            Paint()..color = colours[i],
          );
          if (i < ends.length - 1) {
            canvas.drawRect(
              Rect.fromLTWH(from + (width < 3 ? 3 : width), 0, 2, size.height),
              Paint()..color = const Color(0xFF0C0C0F),
            );
          }
        }
        from = to + (width > 0.01 ? 2 : 0);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.share != share || old.filled != filled || old.colours != colours;
}
