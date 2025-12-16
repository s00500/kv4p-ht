import 'package:flutter/material.dart';

/// Large frequency display widget
class FrequencyDisplay extends StatelessWidget {
  final String frequency;
  final String? memoryName;
  final bool isEditable;
  final VoidCallback? onTap;

  const FrequencyDisplay({
    super.key,
    required this.frequency,
    this.memoryName,
    this.isEditable = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isEditable ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            // Memory name
            if (memoryName != null && memoryName!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  memoryName!,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 16,
                  ),
                ),
              ),
            // Frequency
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  _formatFrequency(frequency),
                  style: const TextStyle(
                    color: Colors.greenAccent,
                    fontSize: 48,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Courier',
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'MHz',
                  style: TextStyle(
                    color: Colors.greenAccent,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
            // Edit indicator
            if (isEditable)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Tap to change',
                  style: TextStyle(
                    color: Colors.white38,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _formatFrequency(String freq) {
    // Ensure format xxx.xxxx
    final parts = freq.split('.');
    final whole = parts[0].padLeft(3, ' ');
    final decimal = parts.length > 1 ? parts[1].padRight(4, '0') : '0000';
    return '$whole.$decimal';
  }
}
