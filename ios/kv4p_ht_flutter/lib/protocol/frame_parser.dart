import 'dart:typed_data';
import 'package:kv4p_ht/core/constants/protocol_constants.dart';

/// Set to true to enable verbose logging for debugging
const bool _kDebugLogging = false;

/// Callback for received commands
typedef CommandCallback = void Function(ReceiveCommand command, Uint8List params);

/// Binary frame parser for KV4P-HT protocol
/// Ported from Protocol.java FrameParser class
class FrameParser {
  final CommandCallback onCommand;

  int _matchedDelimiterTokens = 0;
  int _command = 0;
  int _commandParamLen = 0;
  final Uint8List _commandParams = Uint8List(ProtocolConstants.protoMtu);
  int _paramIndex = 0;

  FrameParser({required this.onCommand});

  /// Process incoming bytes from BLE
  void processBytes(Uint8List data) {
    for (final b in data) {
      _processByte(b);
    }
  }

  void _processByte(int b) {
    final delimiter = ProtocolConstants.commandDelimiter;

    if (_matchedDelimiterTokens < ProtocolConstants.delimiterLength) {
      // Looking for delimiter
      if (b == delimiter[_matchedDelimiterTokens]) {
        _matchedDelimiterTokens++;
      } else {
        _matchedDelimiterTokens = 0;
      }
    } else if (_matchedDelimiterTokens == ProtocolConstants.delimiterLength) {
      // Got delimiter, next byte is command
      _command = b;
      _matchedDelimiterTokens++;
    } else if (_matchedDelimiterTokens == ProtocolConstants.delimiterLength + 1) {
      // First byte of param length (little-endian)
      _commandParamLen = b & 0xFF;
      _matchedDelimiterTokens++;
    } else if (_matchedDelimiterTokens == ProtocolConstants.delimiterLength + 2) {
      // Second byte of param length (little-endian)
      _commandParamLen |= (b & 0xFF) << 8;
      _paramIndex = 0;
      _matchedDelimiterTokens++;

      if (_commandParamLen == 0) {
        // No params, execute command
        _executeCommand();
        _resetParser();
        return;
      }

      if (_commandParamLen > ProtocolConstants.protoMtu) {
        // Invalid length, reset
        _resetParser();
        return;
      }
    } else {
      // Collecting parameters
      if (_paramIndex < _commandParamLen) {
        _commandParams[_paramIndex++] = b;
      }

      if (_paramIndex == _commandParamLen) {
        // All params received, execute command
        _executeCommand();
        _resetParser();
      }
    }
  }

  void _executeCommand() {
    final cmd = ReceiveCommand.fromValue(_command);
    // Only log non-routine commands (skip windowUpdate, rxAudio, sMeterReport)
    if (_kDebugLogging && cmd != null && cmd != ReceiveCommand.windowUpdate &&
        cmd != ReceiveCommand.rxAudio && cmd != ReceiveCommand.sMeterReport) {
      print('[PARSER] Executing command: $_command (${cmd.name}), paramLen: $_commandParamLen');
    }
    if (cmd != null) {
      final params = Uint8List.sublistView(_commandParams, 0, _commandParamLen);
      onCommand(cmd, Uint8List.fromList(params));
    } else {
      if (_kDebugLogging) print('[PARSER] Unknown command value: $_command');
    }
  }

  void _resetParser() {
    _matchedDelimiterTokens = 0;
    _paramIndex = 0;
    _commandParamLen = 0;
  }

  /// Reset parser state (e.g., on disconnect)
  void reset() {
    _resetParser();
  }
}
