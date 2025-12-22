import 'package:flutter/material.dart';
import 'package:kv4p_ht/aprs/parser/aprs_packet.dart';

/// Displays a list of received APRS packets
class PacketList extends StatelessWidget {
  final List<AprsPacket> packets;
  final void Function(AprsPacket)? onPacketTap;

  const PacketList({
    super.key,
    required this.packets,
    this.onPacketTap,
  });

  @override
  Widget build(BuildContext context) {
    if (packets.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.radio,
              size: 64,
              color: Colors.grey[400],
            ),
            const SizedBox(height: 16),
            Text(
              'No packets received',
              style: TextStyle(
                fontSize: 16,
                color: Colors.grey[600],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Tune to an APRS frequency for your region',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[500],
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: packets.length,
      itemBuilder: (context, index) {
        // Show newest first
        final packet = packets[packets.length - 1 - index];
        return PacketListItem(
          packet: packet,
          onTap: () => onPacketTap?.call(packet),
        );
      },
    );
  }
}

/// Single packet item in the list
class PacketListItem extends StatelessWidget {
  final AprsPacket packet;
  final VoidCallback? onTap;

  const PacketListItem({
    super.key,
    required this.packet,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row: source, type icon, time
              Row(
                children: [
                  _buildTypeIcon(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      packet.source.toString(),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Text(
                    _formatTime(packet.receivedTimestamp),
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 4),

              // Path info
              if (packet.digipeaters.isNotEmpty)
                Text(
                  'via ${packet.digiString}',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[500],
                  ),
                ),

              const SizedBox(height: 8),

              // Content based on type
              _buildContent(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeIcon() {
    IconData icon;
    Color color;

    switch (packet.type) {
      case AprsType.position:
      case AprsType.positionWithTimestamp:
        icon = Icons.location_on;
        color = Colors.green;
        break;
      case AprsType.message:
        icon = Icons.message;
        color = Colors.blue;
        break;
      case AprsType.weather:
        icon = Icons.cloud;
        color = Colors.orange;
        break;
      case AprsType.status:
        icon = Icons.info;
        color = Colors.purple;
        break;
      case AprsType.object:
      case AprsType.item:
        icon = Icons.place;
        color = Colors.teal;
        break;
      default:
        icon = Icons.radio;
        color = Colors.grey;
    }

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 20, color: color),
    );
  }

  Widget _buildContent(BuildContext context) {
    switch (packet.type) {
      case AprsType.position:
      case AprsType.positionWithTimestamp:
        return _buildPositionContent();
      case AprsType.message:
        return _buildMessageContent();
      default:
        return _buildGenericContent();
    }
  }

  Widget _buildPositionContent() {
    final pos = packet.position;
    if (pos == null) {
      return _buildGenericContent();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.gps_fixed, size: 14, color: Colors.grey[600]),
            const SizedBox(width: 4),
            Text(
              pos.toDecimalString(),
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        if (packet.comment != null && packet.comment!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              packet.comment!,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[700],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }

  Widget _buildMessageContent() {
    final msg = packet.message;
    if (msg == null) {
      return _buildGenericContent();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'To: ',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[600],
              ),
            ),
            Text(
              msg.targetCallsign,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (msg.isAck)
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'ACK',
                  style: TextStyle(
                    fontSize: 10,
                    color: Colors.green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
        if (!msg.isAck && !msg.isRej)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              msg.messageBody,
              style: const TextStyle(fontSize: 14),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }

  Widget _buildGenericContent() {
    final comment = packet.comment;
    if (comment == null || comment.isEmpty) {
      return Text(
        'DTI: ${packet.dti}',
        style: TextStyle(
          fontSize: 12,
          color: Colors.grey[600],
        ),
      );
    }

    return Text(
      comment,
      style: const TextStyle(fontSize: 13),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);

    if (diff.inSeconds < 60) {
      return '${diff.inSeconds}s ago';
    } else if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    } else if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    } else {
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    }
  }
}

/// Detail view for a single packet
class PacketDetailSheet extends StatelessWidget {
  final AprsPacket packet;

  const PacketDetailSheet({super.key, required this.packet});

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.3,
      maxChildSize: 0.9,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(16),
            children: [
              // Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Source
              _DetailRow(label: 'From', value: packet.source.toString()),
              _DetailRow(label: 'To', value: packet.destination.toString()),

              if (packet.digipeaters.isNotEmpty)
                _DetailRow(label: 'Path', value: packet.digiString),

              _DetailRow(label: 'Type', value: packet.type.name),
              _DetailRow(label: 'DTI', value: packet.dti),

              if (packet.position != null) ...[
                const Divider(),
                _DetailRow(
                  label: 'Position',
                  value: packet.position!.toDecimalString(),
                ),
                _DetailRow(
                  label: 'Symbol',
                  value: '${packet.position!.symbolTable}${packet.position!.symbolCode}',
                ),
              ],

              if (packet.message != null) ...[
                const Divider(),
                _DetailRow(label: 'To', value: packet.message!.targetCallsign),
                _DetailRow(label: 'Message', value: packet.message!.messageBody),
                if (packet.message!.messageNumber.isNotEmpty)
                  _DetailRow(label: 'Msg #', value: packet.message!.messageNumber),
              ],

              if (packet.comment != null && packet.comment!.isNotEmpty) ...[
                const Divider(),
                _DetailRow(label: 'Comment', value: packet.comment!),
              ],

              const Divider(),
              _DetailRow(
                label: 'Received',
                value: _formatDateTime(packet.receivedTimestamp),
              ),

              // Raw data
              const SizedBox(height: 16),
              Text(
                'Raw Payload',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.grey[600],
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey[100],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  String.fromCharCodes(packet.payload),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: Colors.grey[600],
              ),
            ),
          ),
          Expanded(
            child: Text(value),
          ),
        ],
      ),
    );
  }
}
