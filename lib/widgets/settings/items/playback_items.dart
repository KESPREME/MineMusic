// lib/widgets/settings/items/playback_items.dart
//
// The settings on the Playback and Streaming & data pages.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/music_source.dart';
import '../../../providers/music_provider.dart';
import '../../../services/session/session_store.dart';
import '../settings_rows.dart';
import '../settings_segmented.dart';

class AutoQueueItem extends StatelessWidget {
  const AutoQueueItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Auto queue',
      subtitle: 'Keeps playing similar songs when the queue ends',
      value: context
          .select<MusicProvider, bool>((p) => p.isAutoQueueEnabled),
      onChanged: context.read<MusicProvider>().setAutoQueueEnabled,
    );
  }
}

class RememberSessionItem extends StatefulWidget {
  const RememberSessionItem({super.key});

  @override
  State<RememberSessionItem> createState() => _RememberSessionItemState();
}

class _RememberSessionItemState extends State<RememberSessionItem> {
  bool _on = SessionStore.instance.restoreEnabled;

  Future<void> _set(bool value) async {
    setState(() => _on = value);
    await SessionStore.instance.setRestoreEnabled(value);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Remember what I was playing',
      subtitle: _on
          ? 'Reopens on the same song, queue and moment, paused'
          : 'Starts fresh every time',
      value: _on,
      onChanged: _set,
    );
  }
}

class OfflineModeItem extends StatelessWidget {
  const OfflineModeItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Offline mode',
      subtitle: 'Plays only downloaded songs',
      value: context.select<MusicProvider, bool>((p) => p.isOfflineMode),
      onChanged: (_) => context.read<MusicProvider>().toggleOfflineMode(),
    );
  }
}

class MusicSourceItem extends StatelessWidget {
  const MusicSourceItem({super.key});

  @override
  Widget build(BuildContext context) {
    final source = context
        .select<MusicProvider, MusicSource>((p) => p.currentMusicSource);
    return SettingsBlock(
      title: 'Music source',
      detail: source == MusicSource.youtube
          ? 'Streaming from YouTube Music'
          : 'Playing the files on this phone',
      child: SettingsSegmented<MusicSource>(
        semanticPrefix: 'Music source',
        selected: source,
        options: const [
          (MusicSource.youtube, 'Stream'),
          (MusicSource.local, 'Local'),
        ],
        onChanged: context.read<MusicProvider>().setMusicSource,
      ),
    );
  }
}

/// About how much data an hour of [kbps] audio costs: kbps × 3600 / 8 / 1000.
String hourOfData(int kbps) =>
    'about ${(kbps * 3600 / 8 / 1000).round()} MB an hour';

/// Auto, or one of the bitrates.
class _QualityItem extends StatelessWidget {
  const _QualityItem({
    required this.title,
    required this.options,
    required this.current,
    required this.auto,
    required this.onPick,
  });

  final String title;
  final List<int> options;
  final int current;
  final bool auto;
  final ValueChanged<int> onPick;

  /// Stands for Auto among the bitrates.
  static const int _autoKey = -1;

  @override
  Widget build(BuildContext context) {
    final selected = auto
        ? _autoKey
        : (options.contains(current) ? current : null);
    return SettingsBlock(
      title: title,
      detail: auto
          ? 'Auto · follows your connection, ${hourOfData(current)} right now'
          : '$current kbps · ${hourOfData(current)}',
      child: SettingsSegmented<int>(
        semanticPrefix: title,
        selected: selected,
        options: [
          (_autoKey, 'Auto'),
          for (final b in options) (b, '$b'),
        ],
        onChanged: (v) => v == _autoKey
            ? context.read<MusicProvider>().setAutoBitrate(true)
            : onPick(v),
      ),
    );
  }
}

class WifiQualityItem extends StatelessWidget {
  const WifiQualityItem({super.key});

  @override
  Widget build(BuildContext context) {
    final (current, auto) = context.select<MusicProvider, (int, bool)>(
        (p) => (p.wifiBitrate, p.isAutoBitrate));
    return _QualityItem(
      title: 'Wi-Fi quality',
      options: const [64, 128, 256, 320],
      current: current,
      auto: auto,
      onPick: context.read<MusicProvider>().setWifiBitrate,
    );
  }
}

class CellularQualityItem extends StatelessWidget {
  const CellularQualityItem({super.key});

  @override
  Widget build(BuildContext context) {
    final (current, auto) = context.select<MusicProvider, (int, bool)>(
        (p) => (p.cellularBitrate, p.isAutoBitrate));
    return _QualityItem(
      title: 'Cellular quality',
      options: const [32, 64, 128],
      current: current,
      auto: auto,
      onPick: context.read<MusicProvider>().setCellularBitrate,
    );
  }
}

class LowDataItem extends StatelessWidget {
  const LowDataItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Low data mode',
      subtitle: 'Streams at a lower quality to save data',
      value: context.select<MusicProvider, bool>((p) => p.isLowDataMode),
      onChanged: (_) => context.read<MusicProvider>().toggleLowDataMode(),
    );
  }
}

class CanvasCellularItem extends StatelessWidget {
  const CanvasCellularItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Animated covers on mobile data',
      subtitle: 'Loads video covers over a cellular connection',
      value: context
          .select<MusicProvider, bool>((p) => p.canvasOverCellular),
      onChanged: context.read<MusicProvider>().setCanvasOverCellular,
    );
  }
}
