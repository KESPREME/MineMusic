import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_output_service.dart';
import '../components/m3_volume_slider.dart';
import '../tokens/m3_type.dart';
import 'm3_sheet_parts.dart';

Future<void> openM3Output(BuildContext context) => openM3Sheet<void>(
      context,
      label: 'Audio output',
      builder: (_, controller) => _Outputs(controller),
    );

/// The places the sound can come out, and the phone's media volume.
///
/// An app cannot move the system's route, so a row that is not in use opens the
/// system page where the route is managed.
class _Outputs extends StatelessWidget {
  const _Outputs(this.controller);

  final ScrollController controller;

  static IconData _iconFor(String kind) => switch (kind) {
        'bluetooth' => Icons.bluetooth_rounded,
        'wired' => Icons.headphones_rounded,
        'usb' => Icons.usb_rounded,
        'hdmi' => Icons.tv_rounded,
        'phone' => Icons.smartphone_rounded,
        _ => Icons.speaker_rounded,
      };

  void _tap(BuildContext context, AudioOutputService audio,
      AudioOutputDevice device) {
    Navigator.of(context).pop();
    if (device.isActive) return;
    if (device.kind == 'bluetooth') {
      audio.openBluetoothSettings();
    } else {
      audio.openSoundSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = context.watch<AudioOutputService>();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const M3SheetHeading('Audio output'),
        Flexible(
          child: M3SheetScroll(
            controller: controller,
            children: [
              if (audio.outputs.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Text(
                    'No outputs found',
                    style: M3Type.of(context)
                        .baseline
                        .bodyMedium!
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                M3SheetGroup(children: [
                  for (final device in audio.outputs)
                    M3SheetRow(
                      key: ValueKey(device.id),
                      icon: _iconFor(device.kind),
                      label: device.displayName,
                      subtitle: device.isActive ? 'Playing here' : null,
                      active: device.isActive,
                      trailing: device.isActive
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => _tap(context, audio, device),
                    ),
                ]),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: _Volume(audio),
        ),
      ],
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume(this.audio);

  final AudioOutputService audio;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  /// Where the finger has it. The service is not told to notify until it lifts.
  double? _held;

  @override
  Widget build(BuildContext context) => M3VolumeSlider(
        value: (_held ?? widget.audio.volume).clamp(0.0, 1.0),
        onChanged: (value) {
          setState(() => _held = value);
          widget.audio.setDeviceVolume(value, notify: false);
        },
        onChangeEnd: (value) {
          setState(() => _held = null);
          widget.audio.setDeviceVolume(value);
        },
      );
}
