import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' as drift;
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/datasources/local/database.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// Screen for managing channel memories
class MemoriesScreen extends ConsumerStatefulWidget {
  const MemoriesScreen({super.key});

  @override
  ConsumerState<MemoriesScreen> createState() => _MemoriesScreenState();
}

class _MemoriesScreenState extends ConsumerState<MemoriesScreen> {
  @override
  Widget build(BuildContext context) {
    final memoriesAsync = ref.watch(channelMemoriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Channel Memories'),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddEditDialog(context),
        child: const Icon(Icons.add),
      ),
      body: memoriesAsync.when(
        data: (memories) => memories.isEmpty
            ? const Center(
                child: Text('No memories saved.\nTap + to add one.'),
              )
            : ListView.builder(
                itemCount: memories.length,
                itemBuilder: (context, index) {
                  final memory = memories[index];
                  return Dismissible(
                    key: Key('memory_${memory.memoryId}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: Colors.red,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 16),
                      child: const Icon(
                        Icons.delete,
                        color: Colors.white,
                      ),
                    ),
                    confirmDismiss: (direction) async {
                      return await showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Delete Memory'),
                          content: Text(
                              'Delete "${memory.name}"?'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(context).pop(false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(context).pop(true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                    },
                    onDismissed: (direction) async {
                      final db = ref.read(databaseProvider);
                      await db.deleteMemory(memory.memoryId);
                      ref.invalidate(channelMemoriesProvider);
                    },
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text('${index + 1}'),
                      ),
                      title: Text(memory.name),
                      subtitle: Text(
                        '${memory.frequency} MHz${_getOffsetText(memory)}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showAddEditDialog(context, memory: memory),
                    ),
                  );
                },
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Error: $error')),
      ),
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

  void _showAddEditDialog(BuildContext context, {ChannelMemory? memory}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => _AddEditMemorySheet(
        memory: memory,
        onSave: (newMemory) async {
          final db = ref.read(databaseProvider);
          if (memory != null) {
            await db.updateMemory(newMemory);
          } else {
            await db.insertMemory(
              ChannelMemoriesCompanion(
                name: drift.Value(newMemory.name),
                frequency: drift.Value(newMemory.frequency),
                offset: drift.Value(newMemory.offset),
                txTone: drift.Value(newMemory.txTone),
                rxTone: drift.Value(newMemory.rxTone),
                memoryGroup: drift.Value(newMemory.memoryGroup),
                offsetKhz: drift.Value(newMemory.offsetKhz),
                skipDuringScan: drift.Value(newMemory.skipDuringScan),
              ),
            );
          }
          ref.invalidate(channelMemoriesProvider);
        },
      ),
    );
  }
}

class _AddEditMemorySheet extends StatefulWidget {
  final ChannelMemory? memory;
  final Function(ChannelMemory) onSave;

  const _AddEditMemorySheet({
    this.memory,
    required this.onSave,
  });

  @override
  State<_AddEditMemorySheet> createState() => _AddEditMemorySheetState();
}

class _AddEditMemorySheetState extends State<_AddEditMemorySheet> {
  late TextEditingController _nameController;
  late TextEditingController _frequencyController;
  int _offset = 0;
  int _offsetKhz = 600;
  String _txTone = 'None';
  String _rxTone = 'None';

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.memory?.name ?? '');
    _frequencyController = TextEditingController(
      text: widget.memory?.frequency ?? '146.5200',
    );
    _offset = widget.memory?.offset ?? 0;
    _offsetKhz = widget.memory?.offsetKhz ?? 600;
    _txTone = widget.memory?.txTone ?? 'None';
    _rxTone = widget.memory?.rxTone ?? 'None';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _frequencyController.dispose();
    super.dispose();
  }

  void _save() {
    if (_nameController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a name')),
      );
      return;
    }

    final memory = ChannelMemory(
      memoryId: widget.memory?.memoryId ?? 0,
      name: _nameController.text,
      frequency: _frequencyController.text,
      offset: _offset,
      txTone: _txTone,
      rxTone: _rxTone,
      memoryGroup: widget.memory?.memoryGroup,
      offsetKhz: _offsetKhz,
      skipDuringScan: widget.memory?.skipDuringScan ?? false,
    );

    widget.onSave(memory);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.memory == null ? 'Add Memory' : 'Edit Memory',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 16),

            // Name
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g., Local Repeater',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),

            // Frequency
            TextField(
              controller: _frequencyController,
              decoration: const InputDecoration(
                labelText: 'Frequency (MHz)',
                hintText: '146.5200',
                border: OutlineInputBorder(),
              ),
              // Use text keyboard to ensure both . and , are available (iOS locale issue)
              keyboardType: TextInputType.text,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
            ),
            const SizedBox(height: 16),

            // Offset
            DropdownButtonFormField<int>(
              value: _offset,
              decoration: const InputDecoration(
                labelText: 'Offset',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('None (Simplex)')),
                DropdownMenuItem(value: 1, child: Text('Negative (-)')),
                DropdownMenuItem(value: 2, child: Text('Positive (+)')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _offset = value;
                  });
                }
              },
            ),
            const SizedBox(height: 16),

            // Offset kHz (only show if offset is not none)
            if (_offset != 0)
              DropdownButtonFormField<int>(
                value: _offsetKhz,
                decoration: const InputDecoration(
                  labelText: 'Offset Amount (kHz)',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 600, child: Text('600 kHz')),
                  DropdownMenuItem(value: 5000, child: Text('5 MHz')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _offsetKhz = value;
                    });
                  }
                },
              ),
            if (_offset != 0) const SizedBox(height: 16),

            // TX Tone
            DropdownButtonFormField<String>(
              value: _txTone,
              decoration: const InputDecoration(
                labelText: 'TX Tone (PL)',
                border: OutlineInputBorder(),
              ),
              items: CtcssTones.tones
                  .map((tone) => DropdownMenuItem(
                        value: tone,
                        child: Text(tone == 'None' ? 'None' : '$tone Hz'),
                      ))
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _txTone = value;
                  });
                }
              },
            ),
            const SizedBox(height: 16),

            // RX Tone
            DropdownButtonFormField<String>(
              value: _rxTone,
              decoration: const InputDecoration(
                labelText: 'RX Tone (PL)',
                border: OutlineInputBorder(),
              ),
              items: CtcssTones.tones
                  .map((tone) => DropdownMenuItem(
                        value: tone,
                        child: Text(tone == 'None' ? 'None' : '$tone Hz'),
                      ))
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _rxTone = value;
                  });
                }
              },
            ),
            const SizedBox(height: 24),

            // Save button
            ElevatedButton(
              onPressed: _save,
              child: Text(widget.memory == null ? 'Add' : 'Save'),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
