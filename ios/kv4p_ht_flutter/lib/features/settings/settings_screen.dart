import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/features/m17/m17_providers.dart';
import 'package:kv4p_ht/features/m17/widgets/m17_settings_tiles.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// Settings screen
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _squelch = RadioConstants.defaultSquelch;
  int _bandwidth = RadioConstants.wideBandwidth;
  bool _isHighPower = true;
  bool _preEmphasis = false;
  bool _highPass = false;
  bool _lowPass = false;
  FirmwareVersion? _firmwareVersion;
  StreamSubscription<FirmwareVersion?>? _versionSubscription;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _subscribeToFirmwareVersion();
  }

  @override
  void dispose() {
    _versionSubscription?.cancel();
    super.dispose();
  }

  void _subscribeToFirmwareVersion() {
    final radioService = ref.read(radioServiceProvider);
    _firmwareVersion = radioService.firmwareVersion;
    _versionSubscription = radioService.versionStream.listen((version) {
      if (mounted) {
        setState(() => _firmwareVersion = version);
      }
    });
  }

  Future<void> _loadSettings() async {
    final db = ref.read(databaseProvider);
    final squelchStr = await db.getSetting('squelch');
    final bandwidthStr = await db.getSetting('bandwidth');
    final highPowerStr = await db.getSetting('isHighPower');
    final preEmphasisStr = await db.getSetting('preEmphasis');
    final highPassStr = await db.getSetting('highPass');
    final lowPassStr = await db.getSetting('lowPass');

    setState(() {
      _squelch = int.tryParse(squelchStr ?? '') ?? RadioConstants.defaultSquelch;
      _bandwidth = int.tryParse(bandwidthStr ?? '') ?? RadioConstants.wideBandwidth;
      _isHighPower = highPowerStr != 'false';
      _preEmphasis = preEmphasisStr != 'false'; // default on: standard FM pre-/de-emphasis
      _highPass = highPassStr == 'true';
      _lowPass = lowPassStr == 'true';
    });
  }

  Future<void> _saveSetting(String name, String value) async {
    final db = ref.read(databaseProvider);
    await db.setSetting(name, value);
  }

  @override
  Widget build(BuildContext context) {
    final m17Active = ref.watch(m17ActiveProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        children: [
          // Radio Settings
          _SectionHeader(title: 'Radio'),

          // Squelch
          ListTile(
            title: const Text('Squelch'),
            subtitle: Text('Level: $_squelch'),
            trailing: SizedBox(
              width: 200,
              child: Slider(
                value: _squelch.toDouble(),
                min: RadioConstants.minSquelch.toDouble(),
                max: RadioConstants.maxSquelch.toDouble(),
                divisions: RadioConstants.maxSquelch - RadioConstants.minSquelch,
                label: _squelch.toString(),
                onChanged: (value) async {
                  setState(() {
                    _squelch = value.round();
                  });
                  await _saveSetting('squelch', _squelch.toString());
                },
              ),
            ),
          ),

          // Bandwidth
          ListTile(
            title: const Text('Bandwidth'),
            subtitle: m17Active ? const Text('M17 mode uses 25 kHz') : null,
            trailing: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('12.5 kHz')),
                ButtonSegment(value: 1, label: Text('25 kHz')),
              ],
              selected: {_bandwidth},
              onSelectionChanged: (selection) async {
                setState(() {
                  _bandwidth = selection.first;
                });
                await _saveSetting('bandwidth', _bandwidth.toString());
              },
            ),
          ),

          // Power
          SwitchListTile(
            title: const Text('High Power'),
            subtitle: Text(_isHighPower ? 'High (5W)' : 'Low (1W)'),
            value: _isHighPower,
            onChanged: (value) async {
              setState(() {
                _isHighPower = value;
              });
              await _saveSetting('isHighPower', value.toString());

              // Apply to radio if connected
              final radioService = ref.read(radioServiceProvider);
              if (radioService.isConnected) {
                await radioService.setHighPower(value);
              }
            },
          ),

          const Divider(),

          // Audio Filters
          _SectionHeader(title: 'Audio Filters'),
          if (m17Active)
            const ListTile(
              dense: true,
              leading: Icon(Icons.info_outline),
              title: Text('The radio\'s filters are off while M17 mode is on; these choices apply again '
                  'when you switch back to FM.'),
            ),

          SwitchListTile(
            title: const Text('Pre-emphasis'),
            subtitle: const Text('Emphasize high frequencies'),
            value: _preEmphasis,
            onChanged: (value) async {
              setState(() {
                _preEmphasis = value;
              });
              await _saveSetting('preEmphasis', value.toString());
              await _applyFilters();
            },
          ),

          SwitchListTile(
            title: const Text('High-pass Filter'),
            subtitle: const Text('Remove low frequencies'),
            value: _highPass,
            onChanged: (value) async {
              setState(() {
                _highPass = value;
              });
              await _saveSetting('highPass', value.toString());
              await _applyFilters();
            },
          ),

          SwitchListTile(
            title: const Text('Low-pass Filter'),
            subtitle: const Text('Remove high frequencies'),
            value: _lowPass,
            onChanged: (value) async {
              setState(() {
                _lowPass = value;
              });
              await _saveSetting('lowPass', value.toString());
              await _applyFilters();
            },
          ),

          const Divider(),

          // M17 digital voice (firmware 19+)
          _SectionHeader(title: 'M17 Digital Voice'),
          const M17SettingsTiles(),

          const Divider(),

          // About
          _SectionHeader(title: 'About'),

          ListTile(
            title: const Text('KV4P-HT App'),
            subtitle: const Text('Version 1.0.0'),
            trailing: const Icon(Icons.info_outline),
            onTap: () {
              showAboutDialog(
                context: context,
                applicationName: 'KV4P-HT',
                applicationVersion: '1.0.0',
                applicationLegalese: 'Open source ham radio app',
              );
            },
          ),

          // Firmware Info
          _SectionHeader(title: 'Firmware'),

          if (_firmwareVersion != null) ...[
            ListTile(
              title: const Text('Firmware Version'),
              subtitle: Text('v${_firmwareVersion!.version}'),
              leading: const Icon(Icons.memory),
            ),
            ListTile(
              title: const Text('RF Module'),
              subtitle: Text(_firmwareVersion!.rfModuleType.name.toUpperCase()),
              leading: const Icon(Icons.radio),
            ),
            ListTile(
              title: const Text('Radio Module'),
              subtitle: Text(
                _firmwareVersion!.radioModuleFound ? 'SA818 Found' : 'Not Found',
              ),
              leading: Icon(
                _firmwareVersion!.radioModuleFound
                    ? Icons.check_circle
                    : Icons.error,
                color: _firmwareVersion!.radioModuleFound
                    ? Colors.green
                    : Colors.red,
              ),
            ),
            ListTile(
              title: const Text('Features'),
              subtitle: Text(_buildFeatureString()),
              leading: const Icon(Icons.extension),
            ),
          ] else
            const ListTile(
              title: Text('Firmware Info'),
              subtitle: Text('Connect to radio to see firmware info'),
              leading: Icon(Icons.info_outline),
            ),
        ],
      ),
    );
  }

  Future<void> _applyFilters() async {
    final radioService = ref.read(radioServiceProvider);
    if (radioService.isConnected) {
      await radioService.setFilters(
        preEmphasis: _preEmphasis,
        highPass: _highPass,
        lowPass: _lowPass,
      );
    }
  }

  String _buildFeatureString() {
    if (_firmwareVersion == null) return 'Unknown';
    final features = <String>[];
    if (_firmwareVersion!.hasHighLow) features.add('High/Low Power');
    if (_firmwareVersion!.hasPhysicalPtt) features.add('Physical PTT');
    return features.isEmpty ? 'None' : features.join(', ');
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
