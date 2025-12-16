import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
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

  @override
  void initState() {
    super.initState();
    _loadSettings();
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
      _preEmphasis = preEmphasisStr == 'true';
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

          // About
          _SectionHeader(title: 'About'),

          ListTile(
            title: const Text('KV4P-HT'),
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
