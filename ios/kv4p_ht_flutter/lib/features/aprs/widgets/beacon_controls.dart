import 'package:flutter/material.dart';
import 'package:kv4p_ht/aprs/services/beacon_service.dart';

/// Beacon control panel
class BeaconControls extends StatelessWidget {
  final bool isEnabled;
  final BeaconMode mode;
  final Duration interval;
  final DateTime? lastBeaconTime;
  final bool isTransmitting;
  final VoidCallback onSendNow;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<BeaconMode> onModeChanged;
  final ValueChanged<Duration> onIntervalChanged;

  const BeaconControls({
    super.key,
    required this.isEnabled,
    required this.mode,
    required this.interval,
    this.lastBeaconTime,
    required this.isTransmitting,
    required this.onSendNow,
    required this.onEnabledChanged,
    required this.onModeChanged,
    required this.onIntervalChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Icon(
                  Icons.cell_tower,
                  color: isEnabled ? Colors.green : Colors.grey,
                ),
                const SizedBox(width: 8),
                const Text(
                  'Position Beacon',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                Switch(
                  value: isEnabled,
                  onChanged: onEnabledChanged,
                ),
              ],
            ),

            const Divider(),

            // Mode selector
            Row(
              children: [
                const Text('Mode:'),
                const SizedBox(width: 16),
                Expanded(
                  child: SegmentedButton<BeaconMode>(
                    segments: const [
                      ButtonSegment(
                        value: BeaconMode.manual,
                        label: Text('Manual'),
                        icon: Icon(Icons.touch_app),
                      ),
                      ButtonSegment(
                        value: BeaconMode.fixed,
                        label: Text('Fixed'),
                        icon: Icon(Icons.timer),
                      ),
                      ButtonSegment(
                        value: BeaconMode.smart,
                        label: Text('Smart'),
                        icon: Icon(Icons.speed),
                      ),
                    ],
                    selected: {mode},
                    onSelectionChanged: (selection) {
                      onModeChanged(selection.first);
                    },
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // Interval (for fixed mode)
            if (mode == BeaconMode.fixed)
              Row(
                children: [
                  const Text('Interval:'),
                  const SizedBox(width: 16),
                  Expanded(
                    child: DropdownButton<Duration>(
                      value: interval,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(
                          value: Duration(minutes: 1),
                          child: Text('1 minute'),
                        ),
                        DropdownMenuItem(
                          value: Duration(minutes: 2),
                          child: Text('2 minutes'),
                        ),
                        DropdownMenuItem(
                          value: Duration(minutes: 5),
                          child: Text('5 minutes'),
                        ),
                        DropdownMenuItem(
                          value: Duration(minutes: 10),
                          child: Text('10 minutes'),
                        ),
                        DropdownMenuItem(
                          value: Duration(minutes: 15),
                          child: Text('15 minutes'),
                        ),
                        DropdownMenuItem(
                          value: Duration(minutes: 30),
                          child: Text('30 minutes'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          onIntervalChanged(value);
                        }
                      },
                    ),
                  ),
                ],
              ),

            // Smart beacon info
            if (mode == BeaconMode.smart)
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.blue.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: Colors.blue),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'SmartBeaconing adjusts rate based on speed and heading changes',
                        style: TextStyle(fontSize: 12, color: Colors.blue),
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 16),

            // Last beacon info & send button
            Row(
              children: [
                if (lastBeaconTime != null)
                  Expanded(
                    child: Text(
                      'Last: ${_formatTime(lastBeaconTime!)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      'No beacon sent yet',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                      ),
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed: isTransmitting ? null : onSendNow,
                  icon: isTransmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                  label: Text(isTransmitting ? 'Sending...' : 'Send Now'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
  }
}

/// Compact beacon status indicator
class BeaconStatusIndicator extends StatelessWidget {
  final bool isEnabled;
  final bool isTransmitting;
  final DateTime? lastBeaconTime;
  final VoidCallback onTap;

  const BeaconStatusIndicator({
    super.key,
    required this.isEnabled,
    required this.isTransmitting,
    this.lastBeaconTime,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isEnabled
              ? Colors.green.withOpacity(0.1)
              : Colors.grey.withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isEnabled ? Colors.green : Colors.grey,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isTransmitting)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.cell_tower,
                size: 16,
                color: isEnabled ? Colors.green : Colors.grey,
              ),
            const SizedBox(width: 4),
            Text(
              isEnabled ? 'Beacon ON' : 'Beacon OFF',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isEnabled ? Colors.green : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
