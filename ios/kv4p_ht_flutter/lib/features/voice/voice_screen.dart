import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  StreamSubscription<AudioStats>? _statsSubscription;
  late AudioService _audioService;
  AudioStats? _lastStats;
  bool _showDebugHud = true;  // Toggle for debug HUD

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

    // Subscribe to audio stats for debug HUD
    _statsSubscription = _audioService.statsStream.listen((stats) {
      setState(() {
        _lastStats = stats;
      });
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
          // Use text keyboard to ensure both . and , are available (iOS locale issue)
          keyboardType: TextInputType.text,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
          ],
          decoration: const InputDecoration(
            labelText: 'Frequency (MHz)',
            hintText: '146.5200',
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
    // Handle comma as decimal separator (iOS shows comma in some locales)
    final normalizedText = freqText.replaceAll(',', '.');
    final frequency = double.tryParse(normalizedText);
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
    // Stop playback when transmitting - this prevents false underrun counting
    // (the feed loop would otherwise count every 1ms of empty queue as an underrun)
    await _audioService.stopPlayback();

    final radioService = ref.read(radioServiceProvider);
    await radioService.startPtt();

    // Start microphone recording and send audio to radio
    await _audioService.startRecording(
      onOpusFrame: (opusData) {
        radioService.sendTxAudio(opusData);
      },
    );
  }

  Future<void> _stopPtt() async {
    // Stop recording first
    await _audioService.stopRecording();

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
    _statsSubscription?.cancel();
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

            // Debug HUD (tap to toggle)
            if (_showDebugHud && _lastStats != null)
              GestureDetector(
                onTap: () => setState(() => _showDebugHud = !_showDebugHud),
                child: _AudioDebugHud(stats: _lastStats!),
              ),
            if (!_showDebugHud)
              GestureDetector(
                onTap: () => setState(() => _showDebugHud = true),
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Tap to show debug', style: TextStyle(fontSize: 10, color: Colors.grey)),
                ),
              ),

            const SizedBox(height: 8),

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

/// Debug HUD showing audio statistics
class _AudioDebugHud extends StatelessWidget {
  final AudioStats stats;

  const _AudioDebugHud({required this.stats});

  @override
  Widget build(BuildContext context) {
    // Color code based on health
    final gapColor = stats.maxFrameGapMs > 100 ? Colors.red :
                     stats.maxFrameGapMs > 60 ? Colors.orange : Colors.green;
    final underrunColor = stats.underruns > 10 ? Colors.red :
                          stats.underruns > 0 ? Colors.orange : Colors.green;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'AUDIO DEBUG (tap to hide)',
            style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _StatItem('RCV', '${stats.framesReceived}', Colors.white),
              _StatItem('DEC', '${stats.framesDecoded}', Colors.white),
              _StatItem('FED', '${stats.framesFed}', Colors.white),
              _StatItem('Q', '${stats.queueDepth}', Colors.cyan),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _StatItem('UNDER', '${stats.underruns}', underrunColor),
              _StatItem('ERR', '${stats.decodeErrors}', stats.decodeErrors > 0 ? Colors.red : Colors.white),
              _StatItem('GAP', '${stats.maxFrameGapMs}ms', gapColor),
              _StatItem('LATE', '${stats.gapsOver60ms}', stats.gapsOver60ms > 5 ? Colors.orange : Colors.white),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatItem(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: const TextStyle(color: Colors.white54, fontSize: 9)),
          Text(value, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

