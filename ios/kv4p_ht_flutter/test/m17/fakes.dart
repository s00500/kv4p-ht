// Fakes for the M17 tests: a simulated radio behind the BLE link, and a microphone.
import 'dart:async';
import 'dart:typed_data';

import 'package:kv4p_ht/ble/ble_manager.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';

const cmdGroup = 0x03, cmdFilters = 0x04, cmdConfig = 0x06;
const cmdM17Start = 0x0B, cmdM17Voice = 0x0C, cmdM17End = 0x0D;

Uint8List frame(int cmd, [List<int> params = const []]) => Uint8List.fromList(
    [0xDE, 0xAD, 0xBE, 0xEF, cmd, params.length & 0xFF, params.length >> 8, ...params]);

/// BLE link to a simulated radio: records every frame the app writes, answers CONFIG with VERSION.
class FakeBle implements BleManager {
  final int firmware;
  final _data = StreamController<Uint8List>.broadcast();
  final _status = StreamController<BleConnectionStatus>.broadcast();
  final writes = <Uint8List>[];
  bool _connected = true;

  FakeBle({this.firmware = 19});

  @override
  Stream<Uint8List> get dataStream => _data.stream;
  @override
  Stream<BleConnectionStatus> get connectionState => _status.stream;
  @override
  bool get isConnected => _connected;

  @override
  Future<void> write(Uint8List data) async {
    writes.add(Uint8List.fromList(data));
    if (data[4] == cmdConfig) {
      // struct version: ver, radioModuleStatus 'f', windowSize, rfModuleType (4 bytes), features
      scheduleMicrotask(() => receive(0x08, [firmware & 0xFF, firmware >> 8, 0x66, 0, 4, 0, 0, 0, 0, 0, 0, 3]));
    }
  }

  void receive(int cmd, [List<int> params = const []]) => _data.add(frame(cmd, params));

  void txDone({required bool ok, int frames = 0, int underruns = 0, int dropped = 0}) => receive(0x0B, [
        ok ? 1 : 0, frames & 0xFF, frames >> 8, underruns & 0xFF, underruns >> 8, dropped & 0xFF, dropped >> 8 //
      ]);

  void dropLink() {
    _connected = false;
    _status.add(BleConnectionStatus.disconnected);
  }

  List<Uint8List> sent(int cmd) => writes.where((f) => f[4] == cmd).toList();
  List<int> commands() => writes.map((f) => f[4]).toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMic implements M17Microphone {
  void Function(Uint8List)? _onPcm;
  bool recording = false;
  bool fail = false;
  int starts = 0, stops = 0;
  Completer<void>? gate; // holds startPcmRecording until completed

  @override
  Future<bool> startPcmRecording({required void Function(Uint8List pcm16k) onPcm}) async {
    starts++;
    if (gate != null) await gate!.future;
    if (fail) return false;
    _onPcm = onPcm;
    recording = true;
    return true;
  }

  @override
  Future<void> stopRecording() async {
    stops++;
    recording = false;
    _onPcm = null;
  }

  void push(Uint8List pcm) {
    if (recording) _onPcm?.call(pcm);
  }
}

Future<void> settle() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
