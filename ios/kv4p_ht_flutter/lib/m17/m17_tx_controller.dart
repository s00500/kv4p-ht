import 'dart:async';
import 'dart:typed_data';

import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_voice_encoder.dart';

/// What the M17 TX flow needs from the radio (implemented by RadioService).
abstract interface class M17RadioLink {
  bool get isConnected;
  FirmwareVersion? get firmwareVersion;
  RadioMode get mode;
  Stream<RadioMode> get modeStream;
  bool get m17TxActive;
  Stream<M17TxDone> get m17TxDoneStream;
  Future<void> startM17(M17StartParams params);
  Future<void> sendM17Voice(Uint8List payloads);
  Future<void> endM17();
  void abandonM17();
}

/// The microphone as raw 16 kHz PCM16 (implemented by AudioService).
abstract interface class M17Microphone {
  /// Starts recording; [onPcm] receives little-endian PCM16 chunks. False if the recorder failed.
  Future<bool> startPcmRecording({required void Function(Uint8List pcm16k) onPcm});
  Future<void> stopRecording();
}

enum M17TxPhase {
  /// No transmission yet.
  idle,

  /// PTT held: microphone -> Codec2 -> M17_VOICE.
  transmitting,

  /// PTT released, M17_END sent; the radio plays out its queue and unkeys. Ends with M17_TX_DONE.
  finishing,

  /// The radio reported a completed transmission.
  done,

  /// Not started, rejected or aborted (see [M17TxStatus.error]).
  failed,
}

class M17TxStatus {
  final M17TxPhase phase;
  final M17StartParams? params;

  /// Payloads (40 ms each) sent to the radio in this transmission.
  final int payloadsSent;

  /// The radio's report, if one arrived.
  final M17TxDone? result;

  final String? error;

  const M17TxStatus({
    required this.phase,
    this.params,
    this.payloadsSent = 0,
    this.result,
    this.error,
  });

  static const idle = M17TxStatus(phase: M17TxPhase.idle);

  /// A transmission is in progress; a new one must not start before it reports done or failed.
  bool get isBusy => phase == M17TxPhase.transmitting || phase == M17TxPhase.finishing;

  Duration get audioSent => M17Protocol.payloadDuration * payloadsSent;

  M17TxStatus copyWith({M17TxPhase? phase, int? payloadsSent, M17TxDone? result, String? error}) =>
      M17TxStatus(
        phase: phase ?? this.phase,
        params: params,
        payloadsSent: payloadsSent ?? this.payloadsSent,
        result: result ?? this.result,
        error: error ?? this.error,
      );

  @override
  String toString() => 'M17TxStatus(${phase.name}, $params, sent $payloadsSent, $result, $error)';
}

/// Drives one M17 voice transmission per PTT press:
///
/// PTT down: M17_START, then the microphone; every 40 ms of audio becomes two Codec2 3200 frames, sent
/// as one M17_VOICE right away (the radio queues them behind its 1.28 s preamble). PTT up: the
/// microphone stops, the last partial 40 ms is padded and sent, then M17_END. The radio keeps
/// transmitting its queue and reports M17_TX_DONE with its counters; until then (or [doneTimeout])
/// no new transmission starts.
class M17TxController {
  /// Time allowed after M17_END for M17_TX_DONE: the radio's full queue (2.56 s), its unkey delay
  /// (~1.5 s) and margin for BLE.
  static const Duration defaultDoneTimeout = Duration(seconds: 8);

  /// UI updates while transmitting: one status per this many payloads (5 = 200 ms).
  static const int _progressEvery = 5;

  final M17RadioLink _radio;
  final M17Microphone _mic;
  final M17VoiceEncoder Function() _newEncoder;
  final Duration doneTimeout;

  final _statusController = StreamController<M17TxStatus>.broadcast();
  late final StreamSubscription<M17TxDone> _doneSub;
  late final StreamSubscription<RadioMode> _modeSub;

  M17TxStatus _status = M17TxStatus.idle;
  int _session = 0;
  M17VoiceEncoder? _encoder;
  bool _pttHeld = false;
  bool _starting = false;
  bool _recording = false;
  bool _ending = false;
  String? _localError; // shown with the radio's report (e.g. the microphone failed)
  Future<void> _sendChain = Future.value();
  Timer? _doneTimer;

  M17TxController({
    required M17RadioLink radio,
    required M17Microphone microphone,
    M17VoiceEncoder Function()? encoderFactory,
    this.doneTimeout = defaultDoneTimeout,
  })  : _radio = radio,
        _mic = microphone,
        _newEncoder = encoderFactory ?? M17VoiceEncoder.new {
    _doneSub = _radio.m17TxDoneStream.listen(_onTxDone);
    _modeSub = _radio.modeStream.listen((mode) {
      if (mode == RadioMode.stopped && _status.isBusy) {
        _fail('Radio stopped or disconnected');
      }
    });
  }

  M17TxStatus get status => _status;
  Stream<M17TxStatus> get statusStream => _statusController.stream;

  /// Why a transmission cannot start now, or null if it can.
  String? notReadyReason() {
    if (!_radio.isConnected) return 'Radio not connected';
    final version = _radio.firmwareVersion?.version ?? 0;
    if (version < M17Protocol.minFirmwareVersion) {
      return 'M17 needs radio firmware ${M17Protocol.minFirmwareVersion} or newer (radio has $version)';
    }
    if (_status.isBusy || _radio.m17TxActive) return 'Previous M17 transmission is still finishing';
    return switch (_radio.mode) {
      RadioMode.rx => null,
      RadioMode.tx => 'Radio is transmitting',
      RadioMode.stopped => 'Radio is not tuned yet',
      RadioMode.scan => 'Radio is scanning',
    };
  }

  /// PTT pressed. Does nothing while a transmission is still in progress.
  Future<void> pttDown(M17StartParams params) async {
    if (_status.isBusy) return;
    final problem = params.validate() ?? notReadyReason();
    if (problem != null) {
      _emit(M17TxStatus(phase: M17TxPhase.failed, params: params, error: problem));
      return;
    }
    final M17VoiceEncoder encoder;
    try {
      encoder = _newEncoder();
    } catch (e) {
      _emit(M17TxStatus(phase: M17TxPhase.failed, params: params, error: 'Codec2 unavailable: ${_describe(e)}'));
      return;
    }

    final session = ++_session;
    _encoder = encoder;
    _pttHeld = true;
    _starting = true;
    _recording = false;
    _ending = false;
    _localError = null;
    _sendChain = Future.value();
    _emit(M17TxStatus(phase: M17TxPhase.transmitting, params: params));

    try {
      await _radio.startM17(params);
    } catch (e) {
      if (session == _session) _fail('Could not start: ${_describe(e)}');
      return;
    }
    if (session != _session) return; // rejected (M17_TX_DONE) or stopped meanwhile

    final ok = await _mic.startPcmRecording(onPcm: (pcm) => _onPcm(session, pcm));
    if (session != _session) {
      if (ok) await _mic.stopRecording();
      return;
    }
    _starting = false;
    _recording = ok;
    if (!ok) {
      // The radio is already keyed: end the stream cleanly and report the problem with its result.
      _localError = 'Microphone could not be started';
      await _endStream(session);
    } else if (!_pttHeld) {
      await _endStream(session); // released while starting up
    }
  }

  /// PTT released.
  Future<void> pttUp() async {
    _pttHeld = false;
    if (_status.phase != M17TxPhase.transmitting || _starting) return; // pttDown finishes the job
    await _endStream(_session);
  }

  void _onPcm(int session, Uint8List pcm) {
    final encoder = _encoder;
    if (session != _session || encoder == null || _ending) return;
    for (final payload in encoder.addPcm16kBytes(pcm)) {
      _send(() => _radio.sendM17Voice(payload));
    }
    final sent = encoder.payloadsEncoded;
    if (sent ~/ _progressEvery != _status.payloadsSent ~/ _progressEvery) {
      _emit(_status.copyWith(payloadsSent: sent));
    }
  }

  Future<void> _endStream(int session) async {
    if (_ending || session != _session) return;
    _ending = true;
    if (_recording) {
      _recording = false;
      await _mic.stopRecording();
    }
    if (session != _session) return;
    final last = _encoder?.flush();
    if (last != null) _send(() => _radio.sendM17Voice(last));
    _send(_radio.endM17);
    _emit(_status.copyWith(phase: M17TxPhase.finishing, payloadsSent: _encoder?.payloadsEncoded));
    _doneTimer?.cancel();
    _doneTimer = Timer(doneTimeout, () {
      if (session != _session || _status.phase != M17TxPhase.finishing) return;
      _radio.abandonM17();
      _fail('No end-of-transmission report from the radio');
    });
  }

  /// BLE writes go out strictly in order (a VOICE must not overtake another or the END), and a failed
  /// write does not stop the ones after it.
  void _send(Future<void> Function() write) {
    _sendChain = _sendChain.then((_) => write()).catchError((Object _) {});
  }

  void _onTxDone(M17TxDone done) {
    if (!_status.isBusy) return; // not ours (or already timed out)
    final sent = _encoder?.payloadsEncoded ?? _status.payloadsSent;
    final error = _localError ??
        (done.ok
            ? null
            : done.frames == 0
                ? 'The radio rejected the transmission'
                : 'The radio aborted the transmission');
    _finish(_status.copyWith(
      phase: error == null ? M17TxPhase.done : M17TxPhase.failed,
      payloadsSent: sent,
      result: done,
      error: error,
    ));
  }

  void _fail(String error) {
    _finish(_status.copyWith(
      phase: M17TxPhase.failed,
      payloadsSent: _encoder?.payloadsEncoded,
      error: error,
    ));
  }

  /// Ends the session: stops the microphone if needed, frees the encoder and publishes [status].
  void _finish(M17TxStatus status) {
    _session++;
    _doneTimer?.cancel();
    _doneTimer = null;
    _pttHeld = false;
    _starting = false;
    _ending = false;
    if (_recording) {
      _recording = false;
      unawaited(_mic.stopRecording());
    }
    _encoder?.dispose();
    _encoder = null;
    _emit(status);
  }

  static String _describe(Object e) => switch (e) {
        StateError(:final message) => message,
        ArgumentError(:final message) when message != null => '$message',
        _ => '$e',
      };

  void _emit(M17TxStatus status) {
    _status = status;
    if (!_statusController.isClosed) _statusController.add(status);
  }

  void dispose() {
    _doneTimer?.cancel();
    _doneSub.cancel();
    _modeSub.cancel();
    if (_recording) unawaited(_mic.stopRecording());
    _encoder?.dispose();
    _encoder = null;
    _statusController.close();
  }
}
