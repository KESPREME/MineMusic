// Settings for Material You, drawn from the same registry as glass. The page
// rebuilds only when something it shows changes, never on a player tick.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/music_source.dart';
import '../../../providers/music_provider.dart';
import '../../../screens/settings/settings_registry.dart';
import '../../../services/app_platform.dart';
import '../../../services/storage_usage.dart' show formatStorage;
import '../../../services/update/update_models.dart';
import '../../../services/update/update_service.dart';
import '../../../utils/update_format.dart';
import '../../../widgets/settings/items/about_items.dart'
    show kCreditName, openCredit;
import '../../../widgets/settings/items/lock_screen_items.dart'
    show kLockScreenVendorHint;
import '../../../widgets/settings/items/storage_items.dart' show songCount;
import '../../../widgets/settings/settings_search.dart';
import '../../../widgets/settings/storage_card.dart' show StorageMeter;
import '../../../widgets/themed_settings_screen.dart';
import '../../../widgets/update/update_actions.dart' show maybeUpdateService;
import '../../../widgets/update/update_copy.dart';
import '../../../widgets/update/update_view.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_search_field.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../more/m3_route.dart';
import '../more/m3_update_page.dart';
import 'm3_setting_mapping.dart';
import 'm3_setting_rows.dart';

/// Scroll views build all of it, so a found row can be scrolled to.
Widget _all(List<Widget> children) => SliverToBoxAdapter(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

class M3SettingsPage extends StatefulWidget {
  const M3SettingsPage({super.key});

  @override
  State<M3SettingsPage> createState() => _M3SettingsPageState();
}

class _M3SettingsPageState extends State<M3SettingsPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    return M3Page(
      title: 'Settings',
      fadeUnderMini: true,
      slivers: [
        _all([
          Padding(
            padding:
                const EdgeInsets.fromLTRB(kM3PageSide, 0, kM3PageSide, 16),
            child: M3SearchField(
              hint: 'Search settings',
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (searching) _Results(query: _query) else const _Root(),
        ]),
      ],
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    Widget row(String id) =>
        M3SettingAnchor(id: id, child: kM3SettingRows[id]!());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Top(account: row('account')),
        M3SettingsGroup(
            children: [row('quick.eq'), row('playback.transitions')]),
        const _Pages(),
        const _Footer(),
      ],
    );
  }
}

/// The pages, each with what it is set to now.
class _Pages extends StatelessWidget {
  const _Pages();

  @override
  Widget build(BuildContext context) {
    final state = context.select<
        MusicProvider,
        ({
          bool offline,
          MusicSource source,
          bool auto,
          bool lowData,
          int wifi,
          bool synced,
          bool moving,
          int downloads,
        })>((p) => (
          offline: p.isOfflineMode,
          source: p.currentMusicSource,
          auto: p.isAutoBitrate,
          lowData: p.isLowDataMode,
          wifi: p.wifiBitrate,
          synced: p.syncedLyricsEnabled,
          moving: p.animatedCanvasEnabled,
          downloads: p.downloads.metadata.length,
        ));
    var tone = 0;
    Widget page(SettingsPageId id, IconData icon, String value) =>
        M3SettingRow(
          key: ValueKey('page_${id.name}'),
          leading: M3TonalIcon(icon, tone: tone++),
          title: id.title,
          value: value,
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => m3Push(context, ThemedSettingsSubPage(page: id)),
        );
    return M3SettingsGroup(
      children: [
        page(SettingsPageId.appearance, Icons.palette_outlined, ''),
        page(
          SettingsPageId.playback,
          Icons.play_circle_outline_rounded,
          state.offline
              ? 'Offline'
              : (state.source == MusicSource.youtube ? 'Stream' : 'Local'),
        ),
        page(
          SettingsPageId.streaming,
          Icons.wifi_rounded,
          state.lowData
              ? 'Low data'
              : (state.auto ? 'Auto' : '${state.wifi} kbps'),
        ),
        page(SettingsPageId.lyrics, Icons.lyrics_outlined,
            state.synced ? 'Synced' : 'Plain'),
        page(SettingsPageId.artwork, Icons.motion_photos_on_outlined,
            state.moving ? 'On' : 'Off'),
        if (defaultTargetPlatform == TargetPlatform.android)
          M3LockScreenState(
            builder: (value) => page(SettingsPageId.lockScreen,
                Icons.screen_lock_portrait_rounded, value),
          ),
        page(SettingsPageId.storage, Icons.download_for_offline_outlined,
            songCount(state.downloads)),
        const _UpdatePageRow(),
        page(SettingsPageId.about, Icons.info_outline_rounded, ''),
      ],
    );
  }
}

/// Straight to the updater: the installed version, or the one waiting.
class _UpdatePageRow extends StatelessWidget {
  const _UpdatePageRow();

  @override
  Widget build(BuildContext context) {
    final updates = maybeUpdateService(context);
    Widget row(String value, bool waiting) => M3SettingRow(
          key: const ValueKey('page_update'),
          leading: const M3TonalIcon(Icons.system_update_alt_rounded, tone: 1),
          title: 'Software update',
          value: value,
          trailing: waiting
              ? const M3UpdateDot()
              : const Icon(Icons.chevron_right_rounded),
          onTap: () => m3Push(context, const M3UpdatePage()),
        );
    return FutureBuilder<AppInfo>(
      future: AppPlatform.info(),
      builder: (context, snap) {
        final info = snap.data;
        final installed =
            info != null && info.isKnown ? info.versionName : '';
        if (updates == null) return row(installed, false);
        return UpdateSelector<(bool, String?)>(
          listenable: updates,
          select: () => (updates.hasUpdate, updates.release?.id),
          builder: (context, _, __) {
            if (!updates.hasUpdate) return row(installed, false);
            final r = updates.release;
            return row(
              r == null
                  ? 'New'
                  : releaseLabel(r.version, r.build, installed: installed),
              true,
            );
          },
        );
      },
    );
  }
}

/// The account, and under it an update that is waiting.
class _Top extends StatelessWidget {
  const _Top({required this.account});

  final Widget account;

  @override
  Widget build(BuildContext context) {
    final service = maybeUpdateService(context);
    if (service == null) return M3SettingsGroup(children: [account]);
    return UpdateSelector<bool>(
      listenable: service,
      select: () => service.hasUpdate,
      builder: (context, waiting, _) => M3SettingsGroup(
        children: [
          account,
          if (waiting) _UpdateRow(service: service),
        ],
      ),
    );
  }
}

/// The update that is waiting: quiet, and live. While it downloads only its
/// figure and its line move.
class _UpdateRow extends StatefulWidget {
  const _UpdateRow({required this.service});

  final UpdateService service;

  @override
  State<_UpdateRow> createState() => _UpdateRowState();
}

class _UpdateRowState extends State<_UpdateRow>
    with SingleTickerProviderStateMixin {
  late final GlidingProgress _progress = GlidingProgress(
    vsync: this,
    source: widget.service,
    read: () => updateProgressOf(widget.service.state),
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

  String _title() => switch (service.status) {
        UpdateStatus.available => 'Update available',
        UpdateStatus.downloading =>
          'Downloading ${(service.progress * 100).round()}%',
        _ => describeUpdate(service.state, service.installed, DateTime.now())
            .title,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final ink = scheme.onSecondaryContainer;
    return UpdateSelector<(UpdateStatus, ReleaseInfo?)>(
      listenable: service,
      select: () => (service.status, service.release),
      builder: (context, value, _) {
        final (status, r) = value;
        return M3SettingSurface(
          color: scheme.secondaryContainer,
          onTap: () => m3Push(context, const M3UpdatePage()),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
            child: Row(
              children: [
                const M3TonalIcon(Icons.system_update_alt_rounded, tone: 2),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      UpdateSelector<String>(
                        listenable: service,
                        select: _title,
                        builder: (context, title, _) => Text(title,
                            style: M3Type.tabular(
                                type.baseline.bodyLarge!.copyWith(color: ink))),
                      ),
                      if (r != null)
                        Text(
                          'Mine Music ${releaseLabel(r.version, r.build, installed: service.installed.versionName)}',
                          style:
                              type.baseline.bodyMedium!.copyWith(color: ink),
                        ),
                      if (status == UpdateStatus.downloading) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 4,
                          width: double.infinity,
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _UpdateLine(_progress, scheme.primary,
                                  ink.withValues(alpha: 0.16)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Icons.chevron_right_rounded, color: ink),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _UpdateLine extends CustomPainter {
  _UpdateLine(this.progress, this.color, this.track)
      : super(repaint: progress);

  final ValueListenable<double> progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = track);
    final w = size.width * progress.value.clamp(0.0, 1.0);
    if (w <= 0) return;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & Size(w, size.height), radius),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_UpdateLine old) =>
      old.color != color || old.track != track;
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        child: Column(
          children: [
            FutureBuilder<AppInfo>(
              future: AppPlatform.info(),
              builder: (context, snap) {
                final info = snap.data;
                return Text(
                  info != null && info.isKnown
                      ? 'Mine Music ${info.versionName}'
                      : 'Mine Music',
                  style: M3Type.of(context).baseline.bodySmall!.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                );
              },
            ),
            const M3Button(
              label: 'Made with love using Flutter by $kCreditName',
              variant: M3ButtonVariant.text,
              onPressed: openCredit,
            ),
          ],
        ),
      );
}

/// The matching settings themselves, working, under their page's name.
class _Results extends StatelessWidget {
  const _Results({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final index = SettingsSearchIndex(query)..registerAll(settingsRegistry);
    final pages = <SettingsPageId, List<SettingItem>>{};
    for (final item in settingsRegistry) {
      // Asked for every item: visibility reads providers in build.
      final shown = m3Shows(context, item);
      if (shown && index.matches(item.id)) {
        (pages[item.page] ??= []).add(item);
      }
    }
    if (pages.isEmpty) {
      return M3Empty(
        icon: Icons.search_off_rounded,
        title: 'No settings match "${index.needle}"',
        message: 'Try a word for what it does, like "data" or "black".',
      );
    }

    void jump(SettingItem item) {
      FocusManager.instance.primaryFocus?.unfocus();
      m3Push(context,
          ThemedSettingsSubPage(page: item.page, highlight: item.id));
    }

    Widget found(SettingItem item) {
      final row = kM3SettingRows[item.id]!();
      // A row that leads somewhere goes to its place on its page.
      if (item.inline || item.page == SettingsPageId.root) return row;
      return Semantics(
        button: true,
        label: 'Open ${item.title}',
        onTap: () => jump(item),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => jump(item),
          child: AbsorbPointer(child: row),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: page, value: items) in pages.entries) ...[
          M3SectionHeading(
            page.title,
            key: ValueKey('caption_${page.name}'),
            actionLabel: 'Open',
            onAction:
                page == SettingsPageId.root ? null : () => jump(items.first),
          ),
          M3SettingsGroup(
            key: ValueKey('results_${page.name}'),
            children: [
              for (final item in items)
                M3SettingAnchor(id: item.id, child: found(item)),
            ],
          ),
        ],
      ],
    );
  }
}

/// One Settings page, built from the registry.
class M3SettingsSubPage extends StatelessWidget {
  const M3SettingsSubPage({super.key, required this.page, this.highlight});

  final SettingsPageId page;

  /// The setting to scroll to and mark, when a search result led here.
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final groups = <int, List<SettingItem>>{};
    for (final item in settingsRegistry) {
      if (item.page != page || !m3Shows(context, item)) continue;
      (groups[item.group] ??= []).add(item);
    }
    return M3Page(
      title: page.title,
      fadeUnderMini: true,
      slivers: [
        _all([
          if (page == SettingsPageId.storage) const _Storage(),
          if (page == SettingsPageId.about) const _About(),
          for (final rows in groups.values)
            M3SettingsGroup(
              key: ValueKey('group_${rows.first.group}'),
              children: [
                for (final item in rows)
                  M3SettingAnchor(
                    id: item.id,
                    marked: item.id == highlight,
                    child: kM3SettingRows[item.id]!(),
                  ),
              ],
            ),
          if (page == SettingsPageId.lockScreen)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                kLockScreenVendorHint,
                style: M3Type.of(context).baseline.bodySmall!.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
        ]),
      ],
    );
  }
}

class _About extends StatelessWidget {
  const _About();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(M3Corners.largeIncreased),
            child: Image.asset(
              'assets/images/app_logo.png',
              height: 96,
              width: 96,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => Icon(Icons.music_note_rounded,
                  color: scheme.onSurfaceVariant, size: 64),
            ),
          ),
          const SizedBox(height: 16),
          Text('Mine Music',
              style: M3Type.of(context)
                  .emphasized
                  .headlineMedium!
                  .copyWith(color: scheme.onSurface)),
        ],
      ),
    );
  }
}

/// What the app keeps on the phone, as one bar.
class _Storage extends StatefulWidget {
  const _Storage();

  @override
  State<_Storage> createState() => _StorageState();
}

class _StorageState extends State<_Storage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => StorageMeter.instance.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: ListenableBuilder(
        listenable: StorageMeter.instance,
        builder: (context, _) {
          final usage = StorageMeter.instance.usage;
          final parts = [
            ('Downloads', usage?.downloads ?? 0, scheme.primary),
            ('Cached images', usage?.images ?? 0, scheme.tertiary),
            ('Other cache', usage?.other ?? 0, scheme.outline),
          ];
          final total = usage?.total ?? 0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      usage == null ? 'Measuring…' : formatStorage(total),
                      style: M3Type.tabular(type.emphasized.displaySmall!
                          .copyWith(color: scheme.onSurface)),
                    ),
                    Text('used by Mine Music',
                        style: type.baseline.bodyMedium!
                            .copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CustomPaint(
                    size: const Size(double.infinity, 16),
                    painter: _Bar(
                      [for (final p in parts) (p.$2, p.$3)],
                      scheme.surfaceContainerHighest,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final p in parts)
                MergeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                              color: p.$3, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(p.$1,
                              style: type.baseline.bodyMedium!
                                  .copyWith(color: scheme.onSurface)),
                        ),
                        Text(usage == null ? '' : formatStorage(p.$2),
                            style: type.baseline.bodyMedium!
                                .copyWith(color: scheme.onSurfaceVariant)),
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

class _Bar extends CustomPainter {
  _Bar(this.parts, this.ground);

  final List<(int, Color)> parts;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    final total = parts.fold<int>(0, (a, p) => a + p.$1);
    if (total == 0) return;
    var x = 0.0;
    for (final (amount, color) in parts) {
      if (amount == 0) continue;
      // A part that exists is never thinner than a sliver.
      final width = (amount / total * size.width).clamp(3.0, size.width);
      canvas.drawRect(
          Rect.fromLTWH(x, 0, width, size.height), Paint()..color = color);
      x += width + 2;
    }
  }

  @override
  bool shouldRepaint(_Bar old) => true;
}
