import 'package:flutter/material.dart';

/// S-Meter widget showing signal strength
class SMeter extends StatelessWidget {
  final int value; // 0-255 raw RSSI, displayed as 0-9 bars

  const SMeter({
    super.key,
    required this.value,
  });

  /// Convert raw RSSI (0-255) to S-meter units (0-9)
  int get sMeterValue {
    // Map 0-255 to 0-9
    return ((value / 255.0) * 9).round().clamp(0, 9);
  }

  Color _getBarColor(int barIndex) {
    if (barIndex < 3) {
      return Colors.green;
    } else if (barIndex < 6) {
      return Colors.yellow;
    } else {
      return Colors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // S-meter label
        Text(
          'S${sMeterValue}',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        // Bars
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(9, (index) {
            final isActive = index < sMeterValue;
            final barHeight = 20.0 + (index * 3);

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 100),
                width: 12,
                height: barHeight,
                decoration: BoxDecoration(
                  color: isActive
                      ? _getBarColor(index)
                      : Colors.grey.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}
