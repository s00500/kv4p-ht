import 'dart:async';
import 'dart:typed_data';
import 'package:kv4p_ht/ble/ble_manager.dart';
import 'package:kv4p_ht/core/constants/protocol_constants.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/models/channel_memory.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/protocol/frame_parser.dart';
import 'package:kv4p_ht/protocol/protocol_sender.dart';

/// Set to true to enable verbose logging for debugging
const bool _kDebugLogging = false;

/// Main radio service that coordinates BLE, protocol, and radio state
class RadioService {
  final BleManager _bleManager;
  late final FrameParser _frameParser;
  late final ProtocolSender _sender;

  StreamSubscription<Uint8List>? _dataSubscription;
  StreamSubscription<BleConnectionStatus>? _connectionSubscription;

  // State controllers
  final _modeController = StreamController<RadioMode>.broadcast();
  final _sMeterController = StreamController<int>.broadcast();
  final _versionController = StreamController<FirmwareVersion?>.broadcast();
  final _physPttController = StreamController<bool>.broadcast();
  final _rxAudioController = StreamController<Uint8List>.broadcast();

  // Current state
  RadioMode _mode = RadioMode.stopped;
  FirmwareVersion? _firmwareVersion;
  bool _isHighPower = true;
  int _squelch = RadioConstants.defaultSquelch;
  int _bandwidth = RadioConstants.wideBandwidth;
  double _currentTxFreq = RadioConstants.defaultFrequency;
  double _currentRxFreq = RadioConstants.defaultFrequency;
  int _ctcssTx = 0;
  int _ctcssRx = 0;

  // Handshake state
  Completer<FirmwareVersion?>? _versionCompleter;
  Completer<void>? _helloCompleter;
  bool _receivedHello = false;

  // APRS transmissions awaiting COMMAND_APRS_TX_DONE (the firmware handles one at a time)
  Completer<bool>? _aprsTxDone;

  RadioService(this._bleManager) {
    _frameParser = FrameParser(onCommand: _handleCommand);
    _sender = ProtocolSender(_bleManager.write);

    // Listen to BLE data
    _dataSubscription = _bleManager.dataStream.listen((data) {
      _frameParser.processBytes(data);
    });

    // Listen to connection state
    _connectionSubscription = _bleManager.connectionState.listen((status) {
      if (status == BleConnectionStatus.disconnected) {
        _onDisconnected();
      }
    });
  }

  // ============ Streams ============

  Stream<RadioMode> get modeStream => _modeController.stream;
  Stream<int> get sMeterStream => _sMeterController.stream;
  Stream<FirmwareVersion?> get versionStream => _versionController.stream;
  Stream<bool> get physPttStream => _physPttController.stream;
  Stream<Uint8List> get rxAudioStream => _rxAudioController.stream;

  // ============ Getters ============

  RadioMode get mode => _mode;
  FirmwareVersion? get firmwareVersion => _firmwareVersion;
  bool get isConnected => _bleManager.isConnected;
  bool get isHighPower => _isHighPower;
  double get currentTxFreq => _currentTxFreq;
  double get currentRxFreq => _currentRxFreq;
  int get ctcssTx => _ctcssTx;
  int get ctcssRx => _ctcssRx;
  int get squelch => _squelch;
  int get bandwidth => _bandwidth;

  // ============ Radio Control ============

  /// Initialize radio connection after BLE connect
  /// Performs handshake: wait for HELLO, send CONFIG, wait for VERSION
  Future<FirmwareVersion?> initialize({bool isHighPower = true}) async {
    if (_kDebugLogging) print('[RADIO] Initialize called, isConnected: ${_bleManager.isConnected}');
    if (!_bleManager.isConnected) {
      if (_kDebugLogging) print('[RADIO] Not connected, returning null');
      return null;
    }

    _isHighPower = isHighPower;
    _versionCompleter = Completer<FirmwareVersion?>();

    // The ESP32 (firmware 18+) sends HELLO as soon as we subscribe to its notifications, which usually
    // happens before initialize() is called. Older firmware sent it on connect, before the subscription,
    // so it could be missed: wait at most 2 s, then continue anyway.
    if (!_receivedHello) {
      _helloCompleter = Completer<void>();
      await _helloCompleter!.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    }

    if (_kDebugLogging) print('[RADIO] receivedHello: $_receivedHello');
    if (!_receivedHello) {
      // Try anyway - some firmware versions don't send HELLO
      if (_kDebugLogging) print('[RADIO] No HELLO received, continuing anyway');
    }

    // Send STOP then CONFIG
    if (_kDebugLogging) print('[RADIO] Sending STOP command');
    await _sender.stop();
    await Future.delayed(const Duration(milliseconds: 100));
    if (_kDebugLogging) print('[RADIO] Sending CONFIG command (isHighPower: $isHighPower)');
    await _sender.sendConfig(isHighPower);

    // Wait for VERSION response (timeout 60 seconds for radio init)
    if (_kDebugLogging) print('[RADIO] Waiting for VERSION response (60s timeout)...');
    try {
      final version = await _versionCompleter!.future
          .timeout(const Duration(seconds: 60));
      if (_kDebugLogging) print('[RADIO] VERSION received: $version');
      return version;
    } on TimeoutException {
      if (_kDebugLogging) print('[RADIO] VERSION timeout!');
      return null;
    }
  }

  /// Tune to a specific frequency
  Future<void> tuneToFrequency(
    double frequency, {
    int? ctcssTx,
    int? ctcssRx,
    int? squelch,
    int? bandwidth,
  }) async {
    _currentTxFreq = frequency;
    _currentRxFreq = frequency;
    _ctcssTx = ctcssTx ?? _ctcssTx;
    _ctcssRx = ctcssRx ?? _ctcssRx;
    _squelch = squelch ?? _squelch;
    _bandwidth = bandwidth ?? _bandwidth;

    await _sendCurrentGroup();
    _setMode(RadioMode.rx);
  }

  /// Tune to a channel memory
  Future<void> tuneToMemory(ChannelMemory memory, {int? squelch}) async {
    _currentTxFreq = memory.txFrequency;
    _currentRxFreq = memory.rxFrequency;
    _ctcssTx = CtcssTones.indexFromTone(memory.txTone);
    _ctcssRx = CtcssTones.indexFromTone(memory.rxTone);
    _squelch = squelch ?? _squelch;

    await _sendCurrentGroup();
    _setMode(RadioMode.rx);
  }

  /// Start PTT (transmit)
  Future<void> startPtt() async {
    if (_mode != RadioMode.rx) return;

    await _sender.pttDown();
    _setMode(RadioMode.tx);
  }

  /// Stop PTT (receive)
  Future<void> stopPtt() async {
    if (_mode != RadioMode.tx) return;

    await _sender.pttUp();
    _setMode(RadioMode.rx);
  }

  /// Send TX audio data (Opus encoded)
  Future<void> sendTxAudio(Uint8List opusData) async {
    if (_mode != RadioMode.tx) return;
    await _sender.sendTxAudio(opusData);
  }

  /// Send an APRS packet (AX.25 frame with CRC). The ESP32 keys PTT, generates the AFSK and unkeys.
  ///
  /// Completes when the firmware reports the transmission finished (true) or rejected it (false, e.g.
  /// bad FCS). Firmware older than 18 does not report completion; then this completes after [timeout]
  /// with true, as before. Throws if voice PTT is active.
  Future<bool> sendAprsPacket(Uint8List ax25Frame,
      {Duration timeout = const Duration(seconds: 6)}) async {
    if (_mode != RadioMode.rx && _mode != RadioMode.stopped) {
      throw StateError('Cannot send APRS while transmitting voice');
    }
    final done = Completer<bool>();
    _aprsTxDone = done;
    await _sender.sendAprsPacket(ax25Frame);
    final legacy = (_firmwareVersion?.version ?? 0) < 18;
    return done.future.timeout(timeout, onTimeout: () => legacy);
  }

  /// Set high/low power
  Future<void> setHighPower(bool isHigh) async {
    _isHighPower = isHigh;
    if (_firmwareVersion?.hasHighLow == true) {
      await _sender.sendHighLow(isHigh);
    }
  }

  /// Set audio filters
  Future<void> setFilters({
    bool preEmphasis = false,
    bool highPass = false,
    bool lowPass = false,
  }) async {
    await _sender.sendFilters(
      preEmphasis: preEmphasis,
      highPass: highPass,
      lowPass: lowPass,
    );
  }

  /// Enable/disable S-meter reports
  Future<void> enableSMeter(bool enable) async {
    await _sender.sendRssiEnable(enable);
  }

  /// Stop radio operations
  Future<void> stop() async {
    await _sender.stop();
    _setMode(RadioMode.stopped);
  }

  /// Resync current group settings to the radio
  /// Call this after reconnecting to ensure radio matches app state
  Future<void> resyncToRadio() async {
    if (!_bleManager.isConnected) return;
    await _sendCurrentGroup();
    _setMode(RadioMode.rx);
  }

  /// Restore settings from saved values (call on app start)
  void restoreSettings({
    required double frequency,
    required int ctcssTx,
    required int ctcssRx,
    required int squelch,
    required int bandwidth,
  }) {
    _currentTxFreq = frequency;
    _currentRxFreq = frequency;
    _ctcssTx = ctcssTx;
    _ctcssRx = ctcssRx;
    _squelch = squelch;
    _bandwidth = bandwidth;
  }

  // ============ Private Methods ============

  Future<void> _sendCurrentGroup() async {
    final group = RadioGroup(
      bandwidth: _bandwidth,
      txFreq: _currentTxFreq,
      rxFreq: _currentRxFreq,
      ctcssTx: _ctcssTx,
      squelch: _squelch,
      ctcssRx: _ctcssRx,
    );
    await _sender.sendGroup(group);
  }

  void _handleCommand(ReceiveCommand command, Uint8List params) {
    // Only log non-routine commands
    if (_kDebugLogging && command != ReceiveCommand.windowUpdate &&
        command != ReceiveCommand.rxAudio &&
        command != ReceiveCommand.sMeterReport) {
      print('[RADIO] _handleCommand: ${command.name}, params.length: ${params.length}');
    }
    switch (command) {
      case ReceiveCommand.hello:
        if (_kDebugLogging) print('[RADIO] HELLO received!');
        _receivedHello = true;
        _helloCompleter?.complete();
        _helloCompleter = null;
        break;

      case ReceiveCommand.aprsTxDone:
        final ok = params.isNotEmpty && params[0] == 1;
        if (_aprsTxDone != null && !_aprsTxDone!.isCompleted) _aprsTxDone!.complete(ok);
        _aprsTxDone = null;
        break;

      case ReceiveCommand.version:
        if (_kDebugLogging) print('[RADIO] VERSION received, parsing...');
        try {
          _firmwareVersion = FirmwareVersion.fromBytes(params);
          if (_kDebugLogging) print('[RADIO] VERSION parsed: $_firmwareVersion');
          _versionController.add(_firmwareVersion);
          _versionCompleter?.complete(_firmwareVersion);
        } catch (e) {
          if (_kDebugLogging) print('[RADIO] VERSION parse error: $e');
          _versionCompleter?.complete(null);
        }
        break;

      case ReceiveCommand.sMeterReport:
        if (params.isNotEmpty) {
          _sMeterController.add(params[0]);
        }
        break;

      case ReceiveCommand.physPttDown:
        _physPttController.add(true);
        break;

      case ReceiveCommand.physPttUp:
        _physPttController.add(false);
        break;

      case ReceiveCommand.rxAudio:
        _rxAudioController.add(params);
        break;

      case ReceiveCommand.windowUpdate:
        // Flow control - could implement if needed
        break;

      default:
        // Debug messages, etc.
        break;
    }
  }

  void _setMode(RadioMode mode) {
    _mode = mode;
    _modeController.add(mode);
  }

  void _onDisconnected() {
    _frameParser.reset();
    _receivedHello = false;
    if (_aprsTxDone != null && !_aprsTxDone!.isCompleted) _aprsTxDone!.complete(false);
    _aprsTxDone = null;
    _setMode(RadioMode.stopped);
    _firmwareVersion = null;
    _versionController.add(null);
  }

  /// Dispose resources
  void dispose() {
    _dataSubscription?.cancel();
    _connectionSubscription?.cancel();
    _modeController.close();
    _sMeterController.close();
    _versionController.close();
    _physPttController.close();
    _rxAudioController.close();
  }
}
