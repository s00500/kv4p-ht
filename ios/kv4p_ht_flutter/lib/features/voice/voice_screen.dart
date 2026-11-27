import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/protocol/radio_setup.dart';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/aprs/services/aprs_service.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/datasources/local/database.dart' as db;
import 'package:kv4p_ht/data/models/channel_memory.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/features/m17/m17_providers.dart';
import 'package:kv4p_ht/features/m17/widgets/m17_panel.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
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
  final VoidCallback onOpenAprs;

  const VoiceScreen({
    super.key,
    required this.onDisconnect,
    required this.onOpenSettings,
    required this.onOpenMemories,
    required this.onOpenAprs,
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
  bool _showDebugHud = false;  // Toggle for debug HUD (tap to show)

  // Reconnect state
  bool _isReconnecting = false;
  int _reconnectAttempt = 0;
  bool _reconnectFailed = false;
  static const int _maxReconnectAttempts = 3;

  // Test APRS state
  bool _isSendingTestAprs = false;

  // PTT routing: the press that is (or was last) held went to M17, and whether it is still held.
  bool _pttIsM17 = false;
  bool _m17PttHeld = false;

  @override
  void initState() {
    super.initState();
    _audioService = ref.read(audioServiceProvider);
    _initAudio();
    // Load saved frequency settings and tune
    _loadAndTuneToSavedFrequency();
  }

  Future<void> _initAudio() async {
    await _audioService.initialize();

    // Subscribe to RX audio from radio. Cancel earlier subscriptions first: _initAudio also runs after a
    // reconnect, and a second subscription fed every frame into the player twice.
    await _audioSubscription?.cancel();
    await _statsSubscription?.cancel();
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

  Future<void> _loadAndTuneToSavedFrequency() async {
    final db = ref.read(databaseProvider);
    final radioService = ref.read(radioServiceProvider);

    // Load saved settings from database
    final savedFreq = await db.getSetting(RadioConstants.keyLastFrequency);
    final savedTxTone = await db.getSetting(RadioConstants.keyLastTxTone);
    final savedRxTone = await db.getSetting(RadioConstants.keyLastRxTone);
    final savedSquelch = await db.getSetting('squelch');
    final savedBandwidth = await db.getSetting('bandwidth');

    // Parse values with defaults
    final frequency = double.tryParse(savedFreq ?? '') ?? RadioConstants.defaultFrequency;
    final txToneIdx = int.tryParse(savedTxTone ?? '') ?? 0;
    final rxToneIdx = int.tryParse(savedRxTone ?? '') ?? 0;
    final squelch = int.tryParse(savedSquelch ?? '') ?? RadioConstants.defaultSquelch;
    final bandwidth = int.tryParse(savedBandwidth ?? '') ?? RadioConstants.wideBandwidth;

    // Update UI state
    ref.read(currentFrequencyProvider.notifier).state = frequency.toStringAsFixed(4);
    ref.read(currentMemoryNameProvider.notifier).state = 'Simplex';

    // Tune to saved frequency with all settings
    await radioService.tuneToFrequency(
      frequency,
      ctcssTx: txToneIdx,
      ctcssRx: rxToneIdx,
      squelch: squelch,
      bandwidth: bandwidth,
    );
  }

  Future<void> _saveCurrentFrequencySettings() async {
    final db = ref.read(databaseProvider);
    final radioService = ref.read(radioServiceProvider);

    await db.setSetting(RadioConstants.keyLastFrequency, radioService.currentTxFreq.toString());
    await db.setSetting(RadioConstants.keyLastTxTone, radioService.ctcssTx.toString());
    await db.setSetting(RadioConstants.keyLastRxTone, radioService.ctcssRx.toString());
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

    // Save frequency settings for persistence
    await _saveCurrentFrequencySettings();
  }

  Future<void> _tuneToMemory(db.ChannelMemory memory) async {
    if (ref.read(m17TxControllerProvider).status.isBusy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wait until the M17 transmission has finished')),
      );
      return;
    }
    final radioService = ref.read(radioServiceProvider);
    await radioService.tuneToMemory(
      _convertToDataModel(memory),
    );

    setState(() {
      _activeMemoryId = memory.memoryId;
    });
    ref.read(currentFrequencyProvider.notifier).state = memory.frequency;
    ref.read(currentMemoryNameProvider.notifier).state = memory.name;

    // Save frequency settings for persistence
    await _saveCurrentFrequencySettings();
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
    if (ref.read(m17ActiveProvider)) {
      _pttIsM17 = true;
      await _startM17Ptt();
      return;
    }
    _pttIsM17 = false;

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
    if (_pttIsM17) {
      _m17PttHeld = false;
      await ref.read(m17TxControllerProvider).pttUp();
      return;
    }

    // Stop recording first
    await _audioService.stopRecording();

    final radioService = ref.read(radioServiceProvider);
    await radioService.stopPtt();
  }

  /// M17 PTT: M17_START, microphone -> Codec2 -> M17_VOICE (see M17TxController).
  Future<void> _startM17Ptt() async {
    _m17PttHeld = true;
    final notifier = ref.read(m17SettingsProvider.notifier);
    var settings = await ref.read(m17SettingsProvider.future);
    // Without an own M17 callsign the APRS one is used: re-read it in case it was just changed.
    if (settings.usesAprsCallsign) settings = await notifier.reload();
    if (!_m17PttHeld || !mounted) return; // released already
    final problem = settings.problem;
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('M17: $problem'),
          action: SnackBarAction(label: 'Settings', onPressed: widget.onOpenSettings),
        ),
      );
      return;
    }
    await ref.read(m17TxControllerProvider).pttDown(settings.startParams);
  }

  Future<void> _sendTestAprs() async {
    if (_isSendingTestAprs) return;

    setState(() => _isSendingTestAprs = true);

    try {
      final audioService = ref.read(audioServiceProvider);
      final radioService = ref.read(radioServiceProvider);
      final db = ref.read(databaseProvider);

      // Get callsign from settings
      final callsign = await db.getSetting('aprs_callsign') ?? 'N0CALL';
      final ssidStr = await db.getSetting('aprs_ssid');
      final ssid = int.tryParse(ssidStr ?? '7') ?? 7;

      // Create AprsService for sending
      final aprsService = AprsService(
        audioService: audioService,
        radioService: radioService,
      );
      aprsService.setCallsign(callsign, ssid: ssid);

      // Send test message to CQ
      await aprsService.sendMessage('CQ', 'test');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Test APRS sent to CQ'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('APRS error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      setState(() => _isSendingTestAprs = false);
    }
  }

  Future<void> _disconnect() async {
    await _audioSubscription?.cancel();
    await _audioService.stopPlayback();
    final bleManager = ref.read(bleManagerProvider);
    await bleManager.disconnect();
    widget.onDisconnect();
  }

  Future<void> _attemptReconnect() async {
    final bleManager = ref.read(bleManagerProvider);
    final deviceId = bleManager.lastConnectedDeviceId;
    if (deviceId == null) return;

    setState(() {
      _isReconnecting = true;
      _reconnectFailed = false;
      _reconnectAttempt++;
    });

    try {
      await bleManager.connect(deviceId);

      // Wait for connection with timeout
      await for (final status in bleManager.connectionState.timeout(
        const Duration(seconds: 10),
        onTimeout: (sink) => sink.close(),
      )) {
        if (status == BleConnectionStatus.connected) {
          // Re-initialize radio
          final radioService = ref.read(radioServiceProvider);
          final version = await initializeRadio(ref.read(databaseProvider), radioService);
          if (version != null) {
            // Resync frequency/group settings to radio
            await radioService.resyncToRadio();
            // Re-initialize audio
            await _initAudio();
            setState(() {
              _isReconnecting = false;
              _reconnectAttempt = 0;
              _reconnectFailed = false;
            });
            return; // Success!
          }
          break;
        }
        if (status == BleConnectionStatus.error ||
            status == BleConnectionStatus.disconnected) {
          break;
        }
      }
    } catch (e) {
      // Timeout or other error
    }

    // Failed - check if we should retry
    if (_reconnectAttempt < _maxReconnectAttempts) {
      await Future.delayed(const Duration(milliseconds: 500));
      _attemptReconnect(); // Retry
    } else {
      setState(() {
        _isReconnecting = false;
        _reconnectFailed = true;
      });
    }
  }

  void _resetReconnectState() {
    setState(() {
      _reconnectAttempt = 0;
      _reconnectFailed = false;
    });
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
    final m17Active = ref.watch(m17ActiveProvider);
    final m17Phase = (ref.watch(m17TxStatusProvider).valueOrNull ?? M17TxStatus.idle).phase;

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
            icon: const Icon(Icons.cell_tower),
            onPressed: widget.onOpenAprs,
            tooltip: 'APRS',
          ),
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
            _ConnectionStatusBar(
              isConnected: isConnected,
              isReconnecting: _isReconnecting,
              reconnectAttempt: _reconnectAttempt,
              maxAttempts: _maxReconnectAttempts,
              reconnectFailed: _reconnectFailed,
              onReconnect: _attemptReconnect,
              onTryAgain: () {
                _resetReconnectState();
                _attemptReconnect();
              },
              onGoBack: widget.onDisconnect,
            ),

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

            // FM / M17 mode and M17 TX state
            M17Panel(onOpenSettings: widget.onOpenSettings),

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
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Test APRS button
                  _TestAprsButton(
                    enabled: isConnected && radioMode != RadioMode.stopped && !_isSendingTestAprs,
                    isSending: _isSendingTestAprs,
                    onTap: _sendTestAprs,
                  ),
                  const SizedBox(width: 24),
                  // PTT button
                  PttButton(
                    enabled: isConnected && radioMode != RadioMode.stopped,
                    isTransmitting:
                        m17Active ? m17Phase == M17TxPhase.transmitting : radioMode == RadioMode.tx,
                    busy: m17Active && m17Phase == M17TxPhase.finishing,
                    idleLabel: m17Active ? 'M17' : 'PTT',
                    onPttDown: _startPtt,
                    onPttUp: _stopPtt,
                  ),
                ],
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
  final bool isReconnecting;
  final int reconnectAttempt;
  final int maxAttempts;
  final bool reconnectFailed;
  final VoidCallback onReconnect;
  final VoidCallback onTryAgain;
  final VoidCallback onGoBack;

  const _ConnectionStatusBar({
    required this.isConnected,
    required this.isReconnecting,
    required this.reconnectAttempt,
    required this.maxAttempts,
    required this.reconnectFailed,
    required this.onReconnect,
    required this.onTryAgain,
    required this.onGoBack,
  });

  @override
  Widget build(BuildContext context) {
    // Connected state
    if (isConnected) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 4),
        color: Colors.green,
        child: const Text(
          'Connected',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    // Reconnecting state
    if (isReconnecting) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        color: Colors.orange,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Reconnecting... ($reconnectAttempt/$maxAttempts)',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    // Failed after max attempts
    if (reconnectFailed) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
        color: Colors.red,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Reconnect Failed',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 12),
            TextButton(
              onPressed: onTryAgain,
              style: TextButton.styleFrom(
                backgroundColor: Colors.white24,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Try Again',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: onGoBack,
              style: TextButton.styleFrom(
                backgroundColor: Colors.white24,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Go Back',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }

    // Disconnected state (show reconnect button)
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
      color: Colors.red,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'Disconnected',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: onReconnect,
            style: TextButton.styleFrom(
              backgroundColor: Colors.white24,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Reconnect',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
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

/// Test APRS button for sending test messages
class _TestAprsButton extends StatelessWidget {
  final bool enabled;
  final bool isSending;
  final VoidCallback onTap;

  const _TestAprsButton({
    required this.enabled,
    required this.isSending,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color buttonColor;
    if (!enabled) {
      buttonColor = Colors.grey;
    } else if (isSending) {
      buttonColor = Colors.orange;
    } else {
      buttonColor = Colors.blue;
    }

    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 80,
        height: 80,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: buttonColor,
          boxShadow: [
            BoxShadow(
              color: buttonColor.withAlpha(128),
              blurRadius: isSending ? 15 : 8,
              spreadRadius: isSending ? 3 : 1,
            ),
          ],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isSending ? Icons.send : Icons.cell_tower,
                size: 28,
                color: Colors.white,
              ),
              const SizedBox(height: 2),
              Text(
                isSending ? 'TX...' : 'APRS',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

