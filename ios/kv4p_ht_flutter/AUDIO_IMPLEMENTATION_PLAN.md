# iOS Audio Implementation Plan

## Goal
Implement Opus audio decode/playback for receiving radio audio from ESP32.

## Architecture
```
ESP32 → BLE (Opus encoded) → Flutter App → Opus Decode → PCM Playback
```

## Dependencies to Add

```yaml
# pubspec.yaml
dependencies:
  opus_flutter: ^3.0.0      # Opus codec via FFI
  flutter_sound: ^9.2.13    # Audio playback with raw PCM support
```

## Implementation Steps

### 1. Add Dependencies
- Add `opus_flutter` and `flutter_sound` to pubspec.yaml
- Run `flutter pub get`
- For iOS: run `pod install` in ios folder

### 2. Update AudioService (`lib/audio/audio_service.dart`)

Replace placeholder OpusCodec with real implementation:

```dart
import 'package:opus_flutter/opus_flutter.dart';

class OpusCodec {
  late OpusDecoder _decoder;
  late OpusEncoder _encoder;
  bool _isInitialized = false;

  static const int sampleRate = 48000;
  static const int frameSize = 1920; // 40ms at 48kHz
  static const int channels = 1;

  void initialize() {
    _decoder = OpusDecoder(sampleRate: sampleRate, channels: channels);
    _encoder = OpusEncoder(
      sampleRate: sampleRate,
      channels: channels,
      application: Application.audio,
    );
    _isInitialized = true;
  }

  /// Decode Opus frame to PCM Int16
  Int16List decode(Uint8List opusData) {
    if (!_isInitialized) throw StateError('OpusCodec not initialized');
    return _decoder.decode(input: opusData, frameSize: frameSize);
  }

  /// Encode PCM Int16 to Opus
  Uint8List encode(Int16List pcmData) {
    if (!_isInitialized) throw StateError('OpusCodec not initialized');
    return _encoder.encode(input: pcmData, frameSize: frameSize);
  }

  void dispose() {
    if (_isInitialized) {
      _decoder.destroy();
      _encoder.destroy();
    }
    _isInitialized = false;
  }
}
```

### 3. Implement Audio Playback

Update AudioService to use FlutterSound for playback:

```dart
import 'package:flutter_sound/flutter_sound.dart';

class AudioService {
  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  final OpusCodec _codec = OpusCodec();
  StreamController<Food>? _audioSink;

  Future<void> initialize() async {
    await _player.openPlayer();
    _codec.initialize();

    // Configure for low-latency PCM playback
    await _player.startPlayerFromStream(
      codec: Codec.pcm16,
      sampleRate: 48000,
      numChannels: 1,
    );

    _isInitialized = true;
  }

  /// Play Opus audio (decode and output)
  Future<void> playOpusAudio(Uint8List opusData) async {
    if (!_isInitialized) return;

    final pcm = _codec.decode(opusData);
    final bytes = pcm.buffer.asUint8List();

    // Feed to player stream
    _player.foodSink?.add(FoodData(bytes));
  }

  Future<void> dispose() async {
    await _player.stopPlayer();
    await _player.closePlayer();
    _codec.dispose();
  }
}
```

### 4. Wire Up in VoiceScreen

Subscribe to rxAudioStream in VoiceScreen:

```dart
class _VoiceScreenState extends ConsumerState<VoiceScreen> {
  StreamSubscription<Uint8List>? _audioSubscription;
  late AudioService _audioService;

  @override
  void initState() {
    super.initState();
    _audioService = AudioService();
    _initAudio();
  }

  Future<void> _initAudio() async {
    await _audioService.initialize();

    // Subscribe to RX audio from radio
    final radioService = ref.read(radioServiceProvider);
    _audioSubscription = radioService.rxAudioStream.listen((opusData) {
      _audioService.playOpusAudio(opusData);
    });
  }

  @override
  void dispose() {
    _audioSubscription?.cancel();
    _audioService.dispose();
    super.dispose();
  }
}
```

### 5. Add Provider for AudioService

Create provider in `lib/providers/providers.dart`:

```dart
final audioServiceProvider = Provider<AudioService>((ref) {
  final service = AudioService();
  ref.onDispose(() => service.dispose());
  return service;
});
```

## Testing

1. Build and run on iOS device
2. Connect to ESP32 via BLE
3. Tune to a frequency with activity
4. Verify audio plays through speaker

## Notes

- `opus_flutter` uses FFI, should work on iOS
- `flutter_sound` supports raw PCM streaming
- May need to adjust buffer sizes for latency
- Audio session already configured in current AudioService
