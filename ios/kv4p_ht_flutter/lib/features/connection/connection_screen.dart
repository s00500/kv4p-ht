import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/ble/ble_scanner.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// Screen for scanning and connecting to KV4P-HT devices
class ConnectionScreen extends ConsumerStatefulWidget {
  final VoidCallback onConnected;

  const ConnectionScreen({
    super.key,
    required this.onConnected,
  });

  @override
  ConsumerState<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends ConsumerState<ConnectionScreen> {
  bool _isConnecting = false;
  String? _connectingDeviceId;

  @override
  void initState() {
    super.initState();
    // Start scanning automatically
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startScan();
    });
  }

  void _startScan() {
    ref.read(bleScannerProvider).startScan();
  }

  void _stopScan() {
    ref.read(bleScannerProvider).stopScan();
  }

  Future<void> _connectToDevice(Kv4pDevice device) async {
    if (_isConnecting) return;

    setState(() {
      _isConnecting = true;
      _connectingDeviceId = device.id;
    });

    _stopScan();

    try {
      final bleManager = ref.read(bleManagerProvider);
      await bleManager.connect(device.id);

      // Wait for connection
      await for (final status in bleManager.connectionState) {
        if (status == BleConnectionStatus.connected) {
          // Initialize radio
          final radioService = ref.read(radioServiceProvider);
          final version = await radioService.initialize(isHighPower: true);

          if (version != null) {
            // Enable S-meter
            await radioService.enableSMeter(true);
            widget.onConnected();
          } else {
            // Failed to initialize
            await bleManager.disconnect();
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Failed to initialize radio'),
                  backgroundColor: Colors.red,
                ),
              );
            }
          }
          break;
        } else if (status == BleConnectionStatus.error ||
            status == BleConnectionStatus.disconnected) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Failed to connect'),
                backgroundColor: Colors.red,
              ),
            );
          }
          break;
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _connectingDeviceId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final devicesAsync = ref.watch(discoveredDevicesProvider);
    final isScanningAsync = ref.watch(isScanningProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect to KV4P-HT'),
        actions: [
          isScanningAsync.when(
            data: (isScanning) => IconButton(
              icon: Icon(isScanning ? Icons.stop : Icons.refresh),
              onPressed: isScanning ? _stopScan : _startScan,
            ),
            loading: () => const SizedBox.shrink(),
            error: (_, __) => const SizedBox.shrink(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Scanning indicator
          isScanningAsync.when(
            data: (isScanning) => isScanning
                ? const LinearProgressIndicator()
                : const SizedBox(height: 4),
            loading: () => const SizedBox(height: 4),
            error: (_, __) => const SizedBox(height: 4),
          ),

          // Instructions
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Text(
              'Searching for KV4P-HT devices...\nMake sure your radio is powered on.',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ),

          // Device list
          Expanded(
            child: devicesAsync.when(
              data: (devices) => devices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.bluetooth_searching,
                            size: 64,
                            color: Colors.grey,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No devices found',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            onPressed: _startScan,
                            child: const Text('Scan Again'),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: devices.length,
                      itemBuilder: (context, index) {
                        final device = devices[index];
                        final isConnecting =
                            _connectingDeviceId == device.id;

                        return ListTile(
                          leading: Icon(
                            Icons.bluetooth,
                            color: isConnecting
                                ? Colors.blue
                                : Colors.grey,
                          ),
                          title: Text(device.name),
                          subtitle: Text('RSSI: ${device.rssi} dBm'),
                          trailing: isConnecting
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.chevron_right),
                          onTap: isConnecting
                              ? null
                              : () => _connectToDevice(device),
                        );
                      },
                    ),
              loading: () => const Center(
                child: CircularProgressIndicator(),
              ),
              error: (error, _) => Center(
                child: Text('Error: $error'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
