import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/aprs/aprs.dart';
import 'package:kv4p_ht/providers/providers.dart';
import 'aprs_providers.dart';
import 'widgets/packet_list.dart';
import 'widgets/beacon_controls.dart';
import 'widgets/message_composer.dart';

/// Main APRS screen with tabs for packets, messages, and settings
class AprsScreen extends ConsumerStatefulWidget {
  final VoidCallback onBack;

  const AprsScreen({
    super.key,
    required this.onBack,
  });

  @override
  ConsumerState<AprsScreen> createState() => _AprsScreenState();
}

class _AprsScreenState extends ConsumerState<AprsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  AprsService? _aprsService;
  BeaconService? _beaconService;
  AprsMessageService? _messageService;

  // Received packets
  final List<AprsPacket> _packets = [];
  StreamSubscription<AprsPacket>? _packetSubscription;

  // Messages
  List<AprsMessage> _messages = [];
  StreamSubscription<List<AprsMessage>>? _messagesSubscription;
  StreamSubscription<AprsMessage>? _incomingSubscription;

  // Settings
  String _myCallsign = '';
  int _mySsid = 7;
  double _myLat = 0;
  double _myLon = 0;
  String _myComment = 'KV4P-HT Flutter';

  // Beacon state
  bool _beaconEnabled = false;
  BeaconMode _beaconMode = BeaconMode.manual;
  Duration _beaconInterval = const Duration(minutes: 10);

  // TX state
  bool _isTransmitting = false;
  StreamSubscription<bool>? _txSubscription;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final db = ref.read(databaseProvider);

    final callsign = await db.getSetting('aprs_callsign');
    final ssid = await db.getSetting('aprs_ssid');
    final lat = await db.getSetting('aprs_lat');
    final lon = await db.getSetting('aprs_lon');
    final comment = await db.getSetting('aprs_comment');
    final msgSequence = await db.getSetting(aprsMessageSequenceSetting);

    if (!mounted) return;
    ref
        .read(aprsMessageServiceProvider)
        .restoreSequence(int.tryParse(msgSequence ?? '') ?? 0);
    setState(() {
      _myCallsign = callsign ?? '';
      _mySsid = int.tryParse(ssid ?? '7') ?? 7;
      _myLat = double.tryParse(lat ?? '0') ?? 0;
      _myLon = double.tryParse(lon ?? '0') ?? 0;
      _myComment = comment ?? 'KV4P-HT Flutter';
    });

    // Initialize services if callsign is set
    if (_myCallsign.isNotEmpty) {
      _initServices();
    }
  }

  void _initServices() {
    // The services are app-wide (see aprs_providers.dart) so that RX,
    // auto-acks, retries and beacons continue when this screen is closed.
    _aprsService = ref.read(aprsServiceProvider);
    _messageService = ref.read(aprsMessageServiceProvider);
    _beaconService = ref.read(aprsBeaconServiceProvider);

    _aprsService!.setCallsign(_myCallsign, ssid: _mySsid);
    if (_myLat != 0 && _myLon != 0) {
      _aprsService!.setPositionLatLon(_myLat, _myLon);
    }
    _aprsService!.setComment(_myComment);

    // Restore state from the running services
    setState(() {
      _packets
        ..clear()
        ..addAll(_aprsService!.recentPackets);
      _messages = _messageService!.messages;
      _isTransmitting = _aprsService!.isTransmitting;
      _beaconEnabled = _beaconService!.isRunning;
      _beaconMode = _beaconService!.mode;
      _beaconInterval = _beaconService!.fixedInterval;
    });

    _messagesSubscription = _messageService!.messagesStream.listen((messages) {
      setState(() => _messages = messages);
    });
    _incomingSubscription = _messageService!.incomingStream.listen((message) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Message from ${message.peer}: ${message.text}'),
          action: SnackBarAction(
            label: 'View',
            onPressed: () => _tabController.animateTo(1),
          ),
        ),
      );
    });

    // Subscribe to packets
    _packetSubscription = _aprsService!.packetStream.listen((packet) {
      setState(() {
        _packets.add(packet);
        // Keep last 100 packets
        if (_packets.length > 100) {
          _packets.removeAt(0);
        }
      });
    });

    // Subscribe to TX state
    _txSubscription = _aprsService!.txStateStream.listen((isTx) {
      setState(() => _isTransmitting = isTx);
    });

    // Start receiving
    _aprsService!.startReceiving();
  }

  Future<void> _saveSettings() async {
    final db = ref.read(databaseProvider);

    await db.setSetting('aprs_callsign', _myCallsign);
    await db.setSetting('aprs_ssid', _mySsid.toString());
    await db.setSetting('aprs_lat', _myLat.toString());
    await db.setSetting('aprs_lon', _myLon.toString());
    await db.setSetting('aprs_comment', _myComment);
  }

  void _updateCallsign(String callsign, int ssid) {
    setState(() {
      _myCallsign = callsign.toUpperCase();
      _mySsid = ssid;
    });

    _aprsService?.setCallsign(_myCallsign, ssid: _mySsid);
    _saveSettings();

    // Initialize services if not already done
    if (_aprsService == null && _myCallsign.isNotEmpty) {
      _initServices();
    }
  }

  void _updatePosition(double lat, double lon) {
    setState(() {
      _myLat = lat;
      _myLon = lon;
    });

    _aprsService?.setPositionLatLon(lat, lon);
    _saveSettings();
  }

  void _updateComment(String comment) {
    setState(() {
      _myComment = comment;
    });

    _aprsService?.setComment(comment);
    _saveSettings();
  }

  Future<void> _sendBeacon() async {
    if (_aprsService == null) return;

    try {
      await _aprsService!.sendPositionBeacon();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Beacon sent'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _sendMessage(String target, String message) async {
    if (_messageService == null) {
      throw StateError('APRS not configured');
    }

    await _messageService!.send(target, message);
  }

  void _showPacketDetail(AprsPacket packet) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => PacketDetailSheet(packet: packet),
    );
  }

  void _showMessageComposer({String? target}) {
    showDialog(
      context: context,
      builder: (context) => MessageComposer(
        initialTarget: target,
        onSend: _sendMessage,
      ),
    );
  }

  void _toggleBeacon(bool enabled) {
    setState(() => _beaconEnabled = enabled);

    if (enabled) {
      _beaconService?.setMode(_beaconMode);
      _beaconService?.start();
    } else {
      _beaconService?.stop();
    }
  }

  void _setBeaconMode(BeaconMode mode) {
    setState(() => _beaconMode = mode);
    _beaconService?.setMode(mode);

    if (_beaconEnabled) {
      _beaconService?.stop();
      _beaconService?.start();
    }
  }

  void _setBeaconInterval(Duration interval) {
    setState(() => _beaconInterval = interval);
    _beaconService?.setFixedInterval(interval);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _packetSubscription?.cancel();
    _txSubscription?.cancel();
    _messagesSubscription?.cancel();
    _incomingSubscription?.cancel();
    // Services are owned by the providers and keep running
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onBack,
        ),
        title: const Text('APRS'),
        actions: [
          // Stats indicator
          if (_aprsService != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text(
                  '${_packets.length} pkts',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          // New message button
          IconButton(
            icon: const Icon(Icons.message),
            onPressed: _myCallsign.isEmpty ? null : () => _showMessageComposer(),
            tooltip: 'New Message',
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.list), text: 'Packets'),
            Tab(icon: Icon(Icons.forum), text: 'Messages'),
            Tab(icon: Icon(Icons.cell_tower), text: 'Beacon'),
            Tab(icon: Icon(Icons.settings), text: 'Settings'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // Packets tab
          _buildPacketsTab(),

          // Messages tab
          _buildMessagesTab(),

          // Beacon tab
          _buildBeaconTab(),

          // Settings tab
          _buildSettingsTab(),
        ],
      ),
    );
  }

  Widget _buildPacketsTab() {
    if (_myCallsign.isEmpty) {
      return _buildSetupPrompt();
    }

    return Column(
      children: [
        // Status bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: _isTransmitting ? Colors.red.withValues(alpha: 0.1) : Colors.green.withValues(alpha: 0.1),
          child: Row(
            children: [
              Icon(
                _isTransmitting ? Icons.upload : Icons.download,
                size: 16,
                color: _isTransmitting ? Colors.red : Colors.green,
              ),
              const SizedBox(width: 8),
              Text(
                _isTransmitting ? 'Transmitting...' : 'Receiving',
                style: TextStyle(
                  fontWeight: FontWeight.w500,
                  color: _isTransmitting ? Colors.red : Colors.green,
                ),
              ),
              const Spacer(),
              BeaconStatusIndicator(
                isEnabled: _beaconEnabled,
                isTransmitting: _isTransmitting,
                lastBeaconTime: _beaconService?.lastBeaconTime,
                onTap: () => _tabController.animateTo(2),
              ),
            ],
          ),
        ),

        // Packet list
        Expanded(
          child: PacketList(
            packets: _packets,
            onPacketTap: _showPacketDetail,
          ),
        ),
      ],
    );
  }

  Widget _buildMessagesTab() {
    if (_myCallsign.isEmpty) {
      return _buildSetupPrompt();
    }

    if (_messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'No messages yet.\n'
            'Messages to ${_aprsService?.myFullCallsign ?? _myCallsign} '
            'or $_myCallsign appear here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey[600]),
          ),
        ),
      );
    }

    final me = _aprsService?.myFullCallsign ?? _myCallsign;
    return ListView.builder(
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        // Newest first
        final message = _messages[_messages.length - 1 - index];
        final (statusText, statusColor) = _messageStatus(message);
        return MessageListItem(
          from: message.isOutgoing ? me : message.peer,
          to: message.isOutgoing ? message.peer : message.addressee,
          message: message.text,
          time: message.timestamp,
          isOutgoing: message.isOutgoing,
          isAcked: message.status == AprsMessageStatus.acked,
          statusText: statusText,
          statusColor: statusColor,
          onReply: message.isOutgoing
              ? null
              : () => _showMessageComposer(target: message.peer),
          onResend: message.isOutgoing &&
                  (message.status == AprsMessageStatus.failed ||
                      message.status == AprsMessageStatus.rejected)
              ? () => _messageService?.resend(message)
              : null,
        );
      },
    );
  }

  (String?, Color?) _messageStatus(AprsMessage message) {
    switch (message.status) {
      case AprsMessageStatus.pending:
        return (
          message.transmitCount == 0
              ? 'Sending'
              : 'Sent ${message.transmitCount}x, waiting for ack',
          Colors.orange
        );
      case AprsMessageStatus.failed:
        return (message.lastError ?? 'No ack', Colors.red);
      case AprsMessageStatus.rejected:
        return ('Rejected', Colors.red);
      case AprsMessageStatus.sent:
        return ('Sent (no ack requested)', Colors.grey);
      case AprsMessageStatus.acked:
      case AprsMessageStatus.received:
        return (null, null);
    }
  }

  Widget _buildBeaconTab() {
    if (_myCallsign.isEmpty) {
      return _buildSetupPrompt();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          // Beacon controls
          BeaconControls(
            isEnabled: _beaconEnabled,
            mode: _beaconMode,
            interval: _beaconInterval,
            lastBeaconTime: _beaconService?.lastBeaconTime,
            isTransmitting: _isTransmitting,
            onSendNow: _sendBeacon,
            onEnabledChanged: _toggleBeacon,
            onModeChanged: _setBeaconMode,
            onIntervalChanged: _setBeaconInterval,
          ),

          // Current position card
          Card(
            margin: const EdgeInsets.all(8),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.location_on),
                      SizedBox(width: 8),
                      Text(
                        'Your Position',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_myLat == 0 && _myLon == 0)
                    const Text(
                      'Position not set. Go to Settings to configure.',
                      style: TextStyle(color: Colors.grey),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Latitude: ${_myLat.toStringAsFixed(5)}'),
                        Text('Longitude: ${_myLon.toStringAsFixed(5)}'),
                        const SizedBox(height: 8),
                        Text(
                          'Comment: $_myComment',
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),

          // Stats card
          if (_aprsService != null)
            Card(
              margin: const EdgeInsets.all(8),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.analytics),
                        SizedBox(width: 8),
                        Text(
                          'Statistics',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildStatRow('Packets Received', _aprsService!.packetsReceived.toString()),
                    _buildStatRow('Packets Decoded', _aprsService!.packetsDecoded.toString()),
                    _buildStatRow('Decode Errors', _aprsService!.packetErrors.toString()),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        // Callsign section
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Station Identity',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        decoration: const InputDecoration(
                          labelText: 'Callsign',
                          hintText: 'N0CALL',
                          border: OutlineInputBorder(),
                        ),
                        textCapitalization: TextCapitalization.characters,
                        controller: TextEditingController(text: _myCallsign),
                        onSubmitted: (value) {
                          _updateCallsign(value, _mySsid);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 1,
                      child: TextField(
                        decoration: const InputDecoration(
                          labelText: 'SSID',
                          hintText: '7',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        controller: TextEditingController(text: _mySsid.toString()),
                        onSubmitted: (value) {
                          final ssid = int.tryParse(value) ?? 0;
                          _updateCallsign(_myCallsign, ssid.clamp(0, 15));
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        // Position section
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Position',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          labelText: 'Latitude',
                          hintText: '40.7128',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                        controller: TextEditingController(text: _myLat.toStringAsFixed(5)),
                        onSubmitted: (value) {
                          final lat = double.tryParse(value) ?? 0;
                          _updatePosition(lat.clamp(-90, 90), _myLon);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          labelText: 'Longitude',
                          hintText: '-74.0060',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                        controller: TextEditingController(text: _myLon.toStringAsFixed(5)),
                        onSubmitted: (value) {
                          final lon = double.tryParse(value) ?? 0;
                          _updatePosition(_myLat, lon.clamp(-180, 180));
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // TODO: Add GPS button to get current position
                // OutlinedButton.icon(
                //   onPressed: _getCurrentPosition,
                //   icon: const Icon(Icons.my_location),
                //   label: const Text('Use Current Location'),
                // ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        // Comment section
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Status Comment',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Comment',
                    hintText: 'Your status message',
                    border: OutlineInputBorder(),
                  ),
                  controller: TextEditingController(text: _myComment),
                  onSubmitted: _updateComment,
                  maxLength: 43,
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        // APRS Frequency note
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.info_outline, color: Colors.blue),
                    SizedBox(width: 8),
                    Text(
                      'APRS Frequencies',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // North America
                _FrequencyRow(
                  region: 'North America',
                  frequencies: '144.390 MHz (2m)',
                ),
                const SizedBox(height: 8),
                // Europe
                _FrequencyRow(
                  region: 'Europe',
                  frequencies: '144.800 MHz (2m)\n432.500 MHz (70cm)',
                ),
                const Divider(height: 24),
                Text(
                  'APRS data is transmitted at 1200 bit/s (Bell 202 AFSK).',
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSetupPrompt() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.settings,
              size: 64,
              color: Colors.grey[400],
            ),
            const SizedBox(height: 16),
            const Text(
              'Configure APRS',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Set your callsign in the Settings tab to start using APRS.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey[600]),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => _tabController.animateTo(3),
              icon: const Icon(Icons.settings),
              label: const Text('Go to Settings'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

/// Helper widget for frequency info display
class _FrequencyRow extends StatelessWidget {
  final String region;
  final String frequencies;

  const _FrequencyRow({
    required this.region,
    required this.frequencies,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 100,
          child: Text(
            region,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        Expanded(
          child: Text(
            frequencies,
            style: TextStyle(color: Colors.grey[700]),
          ),
        ),
      ],
    );
  }
}
