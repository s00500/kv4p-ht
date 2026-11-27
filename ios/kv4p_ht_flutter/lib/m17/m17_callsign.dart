/// M17 addresses: callsigns of up to 9 characters of the base-40 alphabet (M17 spec, Appendix A).
///
/// The radio encodes them with libm17, which silently turns unknown characters into spaces, so the app
/// checks them strictly before sending COMMAND_HOST_M17_START.
class M17Callsign {
  M17Callsign._();

  /// The base-40 alphabet in value order (0 = space). Lowercase letters are normalized to uppercase.
  static const String alphabet = ' ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-/.';

  static const int maxLength = 9;

  /// Broadcast destination (encoded as 0xFFFFFFFFFFFF).
  static const String broadcast = '@ALL';

  static const String defaultDestination = broadcast;

  /// Trims surrounding spaces and uppercases. Use this on user input before validating or sending.
  static String normalize(String input) => input.trim().toUpperCase();

  /// Whether every character of [s] is in [alphabet].
  static bool _inAlphabet(String s) {
    for (final unit in s.codeUnits) {
      if (!alphabet.codeUnits.contains(unit)) return false;
    }
    return true;
  }

  static String? _validatePlain(String s, int maxLen) {
    if (s.isEmpty) return 'Enter a callsign';
    if (s.length > maxLen) return 'At most $maxLen characters';
    if (!_inAlphabet(s)) return 'Only A-Z, 0-9, space, - / . allowed';
    return null;
  }

  /// Validates a source (own) callsign: 1 to 9 characters of the alphabet after [normalize].
  /// Returns null if valid, otherwise a short message for the UI.
  static String? validateSource(String input) => _validatePlain(normalize(input), maxLength);

  /// Validates a destination: [broadcast], a callsign like [validateSource], or a `#` address
  /// (1 to 8 characters after the `#`, M17 spec hash space). Returns null if valid.
  static String? validateDestination(String input) {
    final s = normalize(input);
    if (s == broadcast) return null;
    if (s.startsWith('#')) {
      final rest = s.substring(1);
      if (rest.isEmpty) return 'Enter an address after #';
      return _validatePlain(rest, maxLength - 1);
    }
    if (s.startsWith('@')) return 'Only @ALL is allowed with @';
    return _validatePlain(s, maxLength);
  }

  static bool isValidSource(String input) => validateSource(input) == null;

  static bool isValidDestination(String input) => validateDestination(input) == null;
}
