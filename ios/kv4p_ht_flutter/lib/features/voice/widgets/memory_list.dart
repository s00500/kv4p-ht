import 'package:flutter/material.dart';
import 'package:kv4p_ht/data/datasources/local/database.dart';

/// Scrollable list of channel memories
class MemoryList extends StatelessWidget {
  final List<ChannelMemory> memories;
  final int? activeMemoryId;
  final Function(ChannelMemory) onMemoryTap;
  final Function(ChannelMemory)? onMemoryLongPress;

  const MemoryList({
    super.key,
    required this.memories,
    this.activeMemoryId,
    required this.onMemoryTap,
    this.onMemoryLongPress,
  });

  @override
  Widget build(BuildContext context) {
    if (memories.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.bookmark_border,
              size: 48,
              color: Colors.grey[400],
            ),
            const SizedBox(height: 8),
            Text(
              'No memories saved',
              style: TextStyle(
                color: Colors.grey[600],
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: memories.length,
      itemBuilder: (context, index) {
        final memory = memories[index];
        final isActive = memory.memoryId == activeMemoryId;

        return ListTile(
          selected: isActive,
          selectedTileColor: Colors.green.withOpacity(0.1),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isActive ? Colors.green : Colors.grey[300],
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  color: isActive ? Colors.white : Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          title: Text(
            memory.name,
            style: TextStyle(
              fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          subtitle: Text(
            '${memory.frequency} MHz${_getOffsetText(memory)}',
            style: const TextStyle(
              fontFamily: 'Courier',
            ),
          ),
          trailing: isActive
              ? const Icon(
                  Icons.volume_up,
                  color: Colors.green,
                )
              : null,
          onTap: () => onMemoryTap(memory),
          onLongPress: onMemoryLongPress != null
              ? () => onMemoryLongPress!(memory)
              : null,
        );
      },
    );
  }

  String _getOffsetText(ChannelMemory memory) {
    switch (memory.offset) {
      case 0:
        return '';
      case 1:
        return ' -${memory.offsetKhz}kHz';
      case 2:
        return ' +${memory.offsetKhz}kHz';
      default:
        return '';
    }
  }
}
