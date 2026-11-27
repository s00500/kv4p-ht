import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/features/m17/m17_providers.dart';
import 'package:kv4p_ht/m17/m17_callsign.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_settings.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// M17 section of the settings screen: mode switch, own callsign, destination and CAN.
class M17SettingsTiles extends ConsumerStatefulWidget {
  const M17SettingsTiles({super.key});

  @override
  ConsumerState<M17SettingsTiles> createState() => _M17SettingsTilesState();
}

class _M17SettingsTilesState extends ConsumerState<M17SettingsTiles> {
  @override
  void initState() {
    super.initState();
    // Picks up an APRS callsign that was changed since the settings were loaded.
    Future.microtask(() => ref.read(m17SettingsProvider.notifier).reload());
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(m17SettingsProvider).valueOrNull ?? const M17Settings();
    final supported = ref.watch(m17SupportedProvider);
    final busy = (ref.watch(m17TxStatusProvider).valueOrNull ?? M17TxStatus.idle).isBusy ||
        (ref.watch(radioModeProvider).valueOrNull ?? RadioMode.stopped) == RadioMode.tx;
    final notifier = ref.read(m17SettingsProvider.notifier);
    final firmware = ref.watch(firmwareVersionProvider).valueOrNull ??
        ref.read(radioServiceProvider).firmwareVersion;

    final String modeSubtitle;
    if (firmware != null && !supported) {
      modeSubtitle = 'Needs radio firmware ${M17Protocol.minFirmwareVersion} or newer (radio has '
          '${firmware.version})';
    } else {
      modeSubtitle = 'PTT sends M17 digital voice (Codec2 3200). Uses 25 kHz and turns the SA818 '
          'filters off. Receive stays FM.';
    }

    return Column(
      children: [
        SwitchListTile(
          title: const Text('M17 Mode'),
          subtitle: Text(modeSubtitle),
          value: settings.enabled,
          onChanged: busy ? null : (value) => notifier.setEnabled(value),
        ),
        ListTile(
          title: const Text('Callsign'),
          subtitle: Text(settings.callsign.isNotEmpty
              ? settings.callsign
              : settings.aprsCallsign.isNotEmpty
                  ? '${settings.aprsCallsign} (APRS callsign)'
                  : 'Not set'),
          trailing: const Icon(Icons.edit),
          onTap: () => _editAddress(
            title: 'M17 Callsign',
            initial: settings.callsign,
            hint: settings.aprsCallsign.isNotEmpty ? settings.aprsCallsign : 'N0CALL',
            helper: settings.aprsCallsign.isNotEmpty
                ? 'Leave empty to use the APRS callsign ${settings.aprsCallsign}'
                : 'Up to 9 characters: A-Z, 0-9, space, - / .',
            validate: (s) => M17Callsign.normalize(s).isEmpty ? null : M17Callsign.validateSource(s),
            save: notifier.setCallsign,
          ),
        ),
        ListTile(
          title: const Text('Destination'),
          subtitle: Text(settings.destination == M17Callsign.broadcast
              ? '${M17Callsign.broadcast} (broadcast)'
              : settings.destination),
          trailing: const Icon(Icons.edit),
          onTap: () => _editAddress(
            title: 'M17 Destination',
            initial: settings.destination,
            hint: M17Callsign.broadcast,
            helper: '${M17Callsign.broadcast} for everyone, or a callsign. Empty resets to '
                '${M17Callsign.broadcast}.',
            validate: (s) =>
                M17Callsign.normalize(s).isEmpty ? null : M17Callsign.validateDestination(s),
            save: notifier.setDestination,
          ),
        ),
        ListTile(
          title: const Text('Channel Access Number'),
          subtitle: const Text('CAN 0 to 15, 0 unless your repeater or group uses another'),
          trailing: DropdownButton<int>(
            value: settings.can,
            items: [
              for (var i = 0; i <= M17Protocol.maxCan; i++) DropdownMenuItem(value: i, child: Text('$i')),
            ],
            onChanged: (value) {
              if (value != null) notifier.setCan(value);
            },
          ),
        ),
      ],
    );
  }

  Future<void> _editAddress({
    required String title,
    required String initial,
    required String hint,
    required String helper,
    required String? Function(String) validate,
    required Future<String?> Function(String) save,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => _AddressDialog(
        title: title,
        initial: initial,
        hint: hint,
        helper: helper,
        validate: validate,
        save: save,
      ),
    );
  }
}

/// Text entry for a callsign or destination, uppercased and checked against the M17 alphabet as typed.
class _AddressDialog extends StatefulWidget {
  final String title;
  final String initial;
  final String hint;
  final String helper;
  final String? Function(String) validate;
  final Future<String?> Function(String) save;

  const _AddressDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.helper,
    required this.validate,
    required this.save,
  });

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  late String? _error = widget.validate(widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_error != null) return;
    final saveError = await widget.save(_controller.text);
    if (!mounted) return;
    if (saveError != null) {
      setState(() => _error = saveError);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [
          _UpperCaseFormatter(),
          LengthLimitingTextInputFormatter(M17Callsign.maxLength),
        ],
        decoration: InputDecoration(
          hintText: widget.hint,
          helperText: widget.helper,
          helperMaxLines: 2,
          errorText: _error,
        ),
        onChanged: (value) => setState(() => _error = widget.validate(value)),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _error == null ? _submit : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
