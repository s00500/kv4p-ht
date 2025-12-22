import 'dart:async';
import 'aprs_service.dart';
import '../parser/position.dart';

/// Beacon timing modes
enum BeaconMode {
  /// Fixed interval beaconing
  fixed,

  /// SmartBeaconing (speed/heading based)
  smart,

  /// Manual only (no auto beacon)
  manual,
}

/// Automatic APRS beacon service
///
/// Supports fixed-interval and SmartBeaconing modes.
class BeaconService {
  final AprsService _aprsService;

  // Configuration
  BeaconMode _mode = BeaconMode.manual;
  Duration _fixedInterval = const Duration(minutes: 10);

  // SmartBeaconing settings
  int _lowSpeedMph = 5;
  int _highSpeedMph = 60;
  Duration _slowRate = const Duration(minutes: 30);
  Duration _fastRate = const Duration(seconds: 90);
  int _turnAngle = 28;
  Duration _turnTime = const Duration(seconds: 15);

  // State
  Timer? _beaconTimer;
  DateTime? _lastBeaconTime;
  double? _lastHeading;
  bool _isRunning = false;

  // Position updates
  StreamSubscription<Position>? _positionSubscription;
  Position? _currentPosition;
  double _currentSpeedMph = 0;
  double _currentHeading = 0;

  BeaconService(this._aprsService);

  // ============ Configuration ============

  /// Set beacon mode
  void setMode(BeaconMode mode) {
    _mode = mode;
    if (_isRunning) {
      stop();
      start();
    }
  }

  /// Set fixed beacon interval
  void setFixedInterval(Duration interval) {
    _fixedInterval = interval;
    if (_isRunning && _mode == BeaconMode.fixed) {
      _restartTimer();
    }
  }

  /// Configure SmartBeaconing parameters
  void configureSmartBeaconing({
    int? lowSpeedMph,
    int? highSpeedMph,
    Duration? slowRate,
    Duration? fastRate,
    int? turnAngle,
    Duration? turnTime,
  }) {
    _lowSpeedMph = lowSpeedMph ?? _lowSpeedMph;
    _highSpeedMph = highSpeedMph ?? _highSpeedMph;
    _slowRate = slowRate ?? _slowRate;
    _fastRate = fastRate ?? _fastRate;
    _turnAngle = turnAngle ?? _turnAngle;
    _turnTime = turnTime ?? _turnTime;
  }

  // ============ Getters ============

  BeaconMode get mode => _mode;
  Duration get fixedInterval => _fixedInterval;
  bool get isRunning => _isRunning;
  DateTime? get lastBeaconTime => _lastBeaconTime;

  // ============ Control ============

  /// Start automatic beaconing
  void start() {
    if (_isRunning || _mode == BeaconMode.manual) return;

    _isRunning = true;

    if (_mode == BeaconMode.fixed) {
      _startFixedBeacon();
    } else if (_mode == BeaconMode.smart) {
      _startSmartBeacon();
    }

    print('[BeaconService] Started in ${_mode.name} mode');
  }

  /// Stop automatic beaconing
  void stop() {
    _isRunning = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _positionSubscription?.cancel();
    _positionSubscription = null;
    print('[BeaconService] Stopped');
  }

  /// Send beacon now (manual trigger)
  Future<void> sendBeaconNow() async {
    if (_aprsService.myCallsign == null || _aprsService.myPosition == null) {
      throw StateError('Callsign and position must be configured');
    }

    await _aprsService.sendPositionBeacon();
    _lastBeaconTime = DateTime.now();
    _lastHeading = _currentHeading;
  }

  /// Update current position (call from GPS)
  void updatePosition(Position position, {double speedMph = 0, double heading = 0}) {
    _currentPosition = position;
    _currentSpeedMph = speedMph;
    _currentHeading = heading;

    // Update APRS service position
    _aprsService.setPosition(position);

    // Check if SmartBeaconing should trigger
    if (_isRunning && _mode == BeaconMode.smart) {
      _checkSmartBeaconTrigger();
    }
  }

  // ============ Private Methods ============

  void _startFixedBeacon() {
    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(_fixedInterval, (_) => _doBeacon());

    // Also send initial beacon
    _doBeacon();
  }

  void _startSmartBeacon() {
    // For SmartBeaconing, we use a faster check interval
    // and decide whether to beacon based on speed/heading
    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _checkSmartBeaconTrigger();
    });
  }

  void _restartTimer() {
    if (!_isRunning) return;

    _beaconTimer?.cancel();
    if (_mode == BeaconMode.fixed) {
      _beaconTimer = Timer.periodic(_fixedInterval, (_) => _doBeacon());
    }
  }

  void _checkSmartBeaconTrigger() {
    if (!_isRunning || _aprsService.isTransmitting) return;

    final now = DateTime.now();
    final timeSinceLastBeacon = _lastBeaconTime != null
        ? now.difference(_lastBeaconTime!)
        : const Duration(hours: 1);

    // Calculate beacon rate based on speed
    final beaconRate = _calculateSmartRate();

    // Check time-based trigger
    if (timeSinceLastBeacon >= beaconRate) {
      _doBeacon();
      return;
    }

    // Check turn-based trigger
    if (_lastHeading != null && _currentSpeedMph >= _lowSpeedMph) {
      final headingChange = (_currentHeading - _lastHeading!).abs();
      final normalizedChange = headingChange > 180 ? 360 - headingChange : headingChange;

      if (normalizedChange >= _turnAngle && timeSinceLastBeacon >= _turnTime) {
        _doBeacon();
        return;
      }
    }
  }

  Duration _calculateSmartRate() {
    if (_currentSpeedMph <= _lowSpeedMph) {
      return _slowRate;
    }

    if (_currentSpeedMph >= _highSpeedMph) {
      return _fastRate;
    }

    // Linear interpolation between slow and fast rates
    final speedRange = _highSpeedMph - _lowSpeedMph;
    final rateRangeSeconds = _slowRate.inSeconds - _fastRate.inSeconds;
    final speedFraction = (_currentSpeedMph - _lowSpeedMph) / speedRange;
    final rateSeconds = _slowRate.inSeconds - (speedFraction * rateRangeSeconds);

    return Duration(seconds: rateSeconds.round());
  }

  Future<void> _doBeacon() async {
    if (_aprsService.isTransmitting) return;

    try {
      await _aprsService.sendPositionBeacon();
      _lastBeaconTime = DateTime.now();
      _lastHeading = _currentHeading;
      print('[BeaconService] Beacon sent at ${_lastBeaconTime}');
    } catch (e) {
      print('[BeaconService] Beacon failed: $e');
    }
  }

  /// Dispose resources
  void dispose() {
    stop();
  }
}
