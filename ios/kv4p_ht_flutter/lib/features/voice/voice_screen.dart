import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/datasources/local/database.dart' as db;
import 'package:kv4p_ht/data/models/channel_memory.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/providers/providers.dart';
import 'package:kv4p_ht/features/voice/widgets/ptt_button.dart';
import 'package:kv4p_ht/features/voice/widgets/s_meter.dart';
import 'package:kv4p_ht/features/voice/widgets/frequency_display.dart';
import 'package:kv4p_ht/features/voice/widgets/memory_list.dart';

/// Main voice operation screen
class VoiceScreen extends ConsumerStatefulWidget {
  final VoidCallback onDisconnect;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenMemories;

  const VoiceScreen({
    super.key,
    required this.onDisconnect,
    required this.onOpenSettings,
    required this.onOpenMemories,
  });

  @override
  ConsumerState<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends ConsumerState<VoiceScreen> {
  int? _activeMemoryId;
  StreamSubscription<Uint8List>? _audioSubscription;
  late AudioService _audioService;

  @override
  void initState() {
    super.initState();
    _audioService = ref.read(audioServiceProvider);
    _initAudio();
    // Set initial frequency
    _tuneToDefaultFrequency();
  }

  Future<void> _initAudio() async {
    await _audioService.initialize();

    // Subscribe to RX audio from radio
    final radioService = ref.read(radioServiceProvider);
    _audioSubscription = radioService.rxAudioStream.listen((opusData) {
      _audioService.playOpusAudio(opusData);
    });
  }

  Future<void> _tuneToDefaultFrequency() async {
    final radioService = ref.read(radioServiceProvider);
    await radioService.tuneToFrequency(146.52);
  }

  void _showFrequencyDialog() {
    final currentFreq = ref.read(currentFrequencyProvider);
    final controller = TextEditingController(text: currentFreq);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter Frequency'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Frequency (MHz)',
            hintText: '146.5200',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
          onSubmitted: (_) => _tuneToEnteredFrequency(controller.text, context),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => _tuneToEnteredFrequency(controller.text, context),
            child: const Text('Tune'),
          ),
        ],
      ),
    );
  }

  Future<void> _tuneToEnteredFrequency(String freqText, BuildContext dialogContext) async {
    final frequency = double.tryParse(freqText);
    if (frequency == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid frequency')),
      );
      return;
    }

    Navigator.of(dialogContext).pop();

    final radioService = ref.read(radioServiceProvider);
    await radioService.tuneToFrequency(frequency);

    setState(() {
      _activeMemoryId = null;
    });
    ref.read(currentFrequencyProvider.notifier).state = freqText;
    ref.read(currentMemoryNameProvider.notifier).state = 'Simplex';
  }

  Future<void> _tuneToMemory(db.ChannelMemory memory) async {
    final radioService = ref.read(radioServiceProvider);
    await radioService.tuneToMemory(
      _convertToDataModel(memory),
    );

    setState(() {
      _activeMemoryId = memory.memoryId;
    });
    ref.read(currentFrequencyProvider.notifier).state = memory.frequency;
    ref.read(currentMemoryNameProvider.notifier).state = memory.name;
  }

  // Convert database model to data model
  ChannelMemory _convertToDataModel(db.ChannelMemory dbMemory) {
    return ChannelMemory(
      memoryId: dbMemory.memoryId,
      name: dbMemory.name,
      frequency: dbMemory.frequency,
      offset: OffsetDirection.values[dbMemory.offset],
      txTone: dbMemory.txTone,
      rxTone: dbMemory.rxTone,
      group: dbMemory.memoryGroup,
      offsetKhz: dbMemory.offsetKhz,
      skipDuringScan: dbMemory.skipDuringScan,
    );
  }

  Future<void> _startPtt() async {
    final radioService = ref.read(radioServiceProvider);
    await radioService.startPtt();
  }

  Future<void> _stopPtt() async {
    final radioService = ref.read(radioServiceProvider);
    await radioService.stopPtt();
  }

  Future<void> _disconnect() async {
    await _audioSubscription?.cancel();
    await _audioService.stopPlayback();
    final bleManager = ref.read(bleManagerProvider);
    await bleManager.disconnect();
    widget.onDisconnect();
  }

  @override
  void dispose() {
    _audioSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frequency = ref.watch(currentFrequencyProvider);
    final memoryName = ref.watch(currentMemoryNameProvider);
    final radioModeAsync = ref.watch(radioModeProvider);
    final sMeterAsync = ref.watch(sMeterProvider);
    final connectionStatusAsync = ref.watch(connectionStatusProvider);
    final memoriesAsync = ref.watch(channelMemoriesProvider);

    final radioMode = radioModeAsync.valueOrNull ?? RadioMode.stopped;
    final sMeterValue = sMeterAsync.valueOrNull ?? 0;
    // Check both the stream value and the direct isConnected property
    // The stream might not have emitted yet, but isConnected is always current
    final bleManager = ref.read(bleManagerProvider);
    final isConnected = bleManager.isConnected ||
        connectionStatusAsync.valueOrNull == BleConnectionStatus.connected;

    return Scaffold(
      appBar: AppBar(
        title: const Text('KV4P-HT'),
        actions: [
          IconButton(
            icon: const Icon(Icons.bookmark),
            onPressed: widget.onOpenMemories,
            tooltip: 'Memories',
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: widget.onOpenSettings,
            tooltip: 'Settings',
          ),
          IconButton(
            icon: const Icon(Icons.bluetooth_disabled),
            onPressed: _disconnect,
            tooltip: 'Disconnect',
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Connection status indicator
            _ConnectionStatusBar(isConnected: isConnected),

            // Frequency display
            Padding(
              padding: const EdgeInsets.all(16),
              child: FrequencyDisplay(
                frequency: frequency,
                memoryName: memoryName,
                isEditable: radioMode == RadioMode.rx,
                onTap: _showFrequencyDialog,
              ),
            ),

            // S-meter
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SMeter(value: sMeterValue),
            ),

            const SizedBox(height: 16),

            // Memory list
            Expanded(
              child: memoriesAsync.when(
                data: (memories) => MemoryList(
                  memories: memories,
                  activeMemoryId: _activeMemoryId,
                  onMemoryTap: _tuneToMemory,
                  onMemoryLongPress: (memory) {
                    // TODO: Open edit dialog
                  },
                ),
                loading: () => const Center(
                  child: CircularProgressIndicator(),
                ),
                error: (error, _) => Center(
                  child: Text('Error: $error'),
                ),
              ),
            ),

            // Bottom controls
            Padding(
              padding: const EdgeInsets.all(24),
              child: PttButton(
                enabled: isConnected && radioMode != RadioMode.stopped,
                isTransmitting: radioMode == RadioMode.tx,
                onPttDown: _startPtt,
                onPttUp: _stopPtt,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionStatusBar extends StatelessWidget {
  final bool isConnected;

  const _ConnectionStatusBar({required this.isConnected});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4),
      color: isConnected ? Colors.green : Colors.red,
      child: Text(
        isConnected ? 'Connected' : 'Disconnected',
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

