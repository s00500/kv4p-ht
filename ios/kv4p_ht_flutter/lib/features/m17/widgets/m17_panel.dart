import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/features/m17/m17_providers.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_settings.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// FM / M17 switch and, in M17 mode, the station line and the state of the last transmission.
class M17Panel extends ConsumerWidget {
  final VoidCallback onOpenSettings;

  const M17Panel({super.key, required this.onOpenSettings});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(m17SettingsProvider).valueOrNull ?? const M17Settings();
    final supported = ref.watch(m17SupportedProvider);
    final active = settings.enabled && supported;
    final status = ref.watch(m17TxStatusProvider).valueOrNull ?? M17TxStatus.idle;
    final radioMode = ref.watch(radioModeProvider).valueOrNull ?? RadioMode.stopped;
    final canSwitch = !status.isBusy && radioMode != RadioMode.tx;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SegmentedButton<bool>(
                segments: [
                  const ButtonSegment(value: false, label: Text('FM')),
                  ButtonSegment(value: true, label: const Text('M17'), enabled: supported || settings.enabled),
                ],
                selected: {settings.enabled},
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                onSelectionChanged: canSwitch
                    ? (selection) => ref.read(m17SettingsProvider.notifier).setEnabled(selection.first)
                    : null,
              ),
              const SizedBox(width: 12),
              if (settings.enabled && !supported)
                Expanded(
                  child: Text(
                    'M17 needs radio firmware ${M17Protocol.minFirmwareVersion} or newer',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              if (active)
                Expanded(
                  child: InkWell(
                    onTap: onOpenSettings,
                    child: Text(
                      '${settings.effectiveCallsign.isEmpty ? 'no callsign' : settings.effectiveCallsign}'
                      ' → ${settings.destination}  CAN ${settings.can}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          if (active) _StatusLine(status: status, settingsProblem: settings.problem),
        ],
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  final M17TxStatus status;
  final String? settingsProblem;

  const _StatusLine({required this.status, required this.settingsProblem});

  static String _seconds(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

  static String counters(M17TxDone r) =>
      '${r.frames} frames, ${r.underruns} underruns, ${r.dropped} dropped';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (IconData icon, Color color, String text) = switch (status.phase) {
      M17TxPhase.idle => settingsProblem != null
          ? (Icons.warning_amber, scheme.error, settingsProblem!)
          : (Icons.check_circle_outline, scheme.onSurfaceVariant, 'Ready, hold PTT to transmit M17'),
      M17TxPhase.transmitting => (Icons.mic, Colors.red, 'Transmitting ${_seconds(status.audioSent)}'),
      M17TxPhase.finishing => (
          Icons.hourglass_top,
          Colors.orange,
          'Finishing, the radio sends ${_seconds(status.audioSent)} of voice'
        ),
      M17TxPhase.done => (
          Icons.check_circle,
          Colors.green,
          'Sent ${_seconds(status.result!.airTime)}: ${counters(status.result!)}'
        ),
      M17TxPhase.failed => (
          Icons.error_outline,
          scheme.error,
          status.result == null ? status.error ?? 'Failed' : '${status.error} (${counters(status.result!)})'
        ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}
