import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// APRS message composer dialog
class MessageComposer extends StatefulWidget {
  final String? initialTarget;
  final Future<void> Function(String target, String message) onSend;

  const MessageComposer({
    super.key,
    this.initialTarget,
    required this.onSend,
  });

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  late final TextEditingController _targetController;
  late final TextEditingController _messageController;
  bool _isSending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _targetController = TextEditingController(text: widget.initialTarget ?? 'CQ');
    _messageController = TextEditingController();
  }

  @override
  void dispose() {
    _targetController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final target = _targetController.text.trim().toUpperCase();
    final message = _messageController.text.trim();

    if (target.isEmpty) {
      setState(() => _error = 'Enter a callsign');
      return;
    }

    if (message.isEmpty) {
      setState(() => _error = 'Enter a message');
      return;
    }

    if (message.length > 67) {
      setState(() => _error = 'Message too long (max 67 chars)');
      return;
    }

    setState(() {
      _isSending = true;
      _error = null;
    });

    try {
      await widget.onSend(target, message);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isSending = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.message),
          SizedBox(width: 8),
          Text('Send Message'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Target callsign
            TextField(
              controller: _targetController,
              decoration: const InputDecoration(
                labelText: 'To (Callsign)',
                hintText: 'N0CALL-9',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
                LengthLimitingTextInputFormatter(9),
              ],
              enabled: !_isSending,
            ),

            const SizedBox(height: 16),

            // Message body
            TextField(
              controller: _messageController,
              decoration: InputDecoration(
                labelText: 'Message',
                hintText: 'Your message here...',
                prefixIcon: const Icon(Icons.edit),
                border: const OutlineInputBorder(),
                counterText: '${_messageController.text.length}/67',
              ),
              maxLines: 3,
              maxLength: 67,
              enabled: !_isSending,
              onChanged: (_) => setState(() {}),
            ),

            // Error message
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSending ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: _isSending ? null : _send,
          icon: _isSending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send),
          label: Text(_isSending ? 'Sending...' : 'Send'),
        ),
      ],
    );
  }
}

/// Message list item for sent/received messages
class MessageListItem extends StatelessWidget {
  final String from;
  final String to;
  final String message;
  final DateTime time;
  final bool isOutgoing;
  final bool isAcked;
  final VoidCallback? onReply;

  /// Delivery state shown under the message (e.g. "waiting for ack")
  final String? statusText;
  final Color? statusColor;

  /// Shown for outgoing messages that failed or were rejected
  final VoidCallback? onResend;

  const MessageListItem({
    super.key,
    required this.from,
    required this.to,
    required this.message,
    required this.time,
    required this.isOutgoing,
    this.isAcked = false,
    this.onReply,
    this.statusText,
    this.statusColor,
    this.onResend,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: isOutgoing ? Colors.blue.withValues(alpha: 0.05) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Icon(
                  isOutgoing ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 16,
                  color: isOutgoing ? Colors.blue : Colors.green,
                ),
                const SizedBox(width: 4),
                Text(
                  isOutgoing ? 'To: $to' : 'From: $from',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (isAcked)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 12, color: Colors.green),
                        SizedBox(width: 2),
                        Text(
                          'ACK',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.green,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(width: 8),
                Text(
                  _formatTime(time),
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[600],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // Message body
            Text(
              message,
              style: const TextStyle(fontSize: 14),
            ),

            // Delivery state for outgoing messages
            if (statusText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  statusText!,
                  style: TextStyle(
                    fontSize: 11,
                    color: statusColor ?? Colors.grey[600],
                  ),
                ),
              ),

            if (onResend != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onResend,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Resend'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),

            // Reply button for incoming messages
            if (!isOutgoing && onReply != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onReply,
                  icon: const Icon(Icons.reply, size: 16),
                  label: const Text('Reply'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
}

/// Quick reply bar
class QuickReplyBar extends StatefulWidget {
  final String targetCallsign;
  final Future<void> Function(String message) onSend;
  final VoidCallback onClose;

  const QuickReplyBar({
    super.key,
    required this.targetCallsign,
    required this.onSend,
    required this.onClose,
  });

  @override
  State<QuickReplyBar> createState() => _QuickReplyBarState();
}

class _QuickReplyBarState extends State<QuickReplyBar> {
  final _controller = TextEditingController();
  bool _isSending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _controller.text.trim();
    if (message.isEmpty) return;

    setState(() => _isSending = true);

    try {
      await widget.onSend(message);
      _controller.clear();
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: widget.onClose,
              tooltip: 'Close',
            ),
            Expanded(
              child: TextField(
                controller: _controller,
                decoration: InputDecoration(
                  hintText: 'Reply to ${widget.targetCallsign}...',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  isDense: true,
                ),
                maxLength: 67,
                maxLines: 1,
                enabled: !_isSending,
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: _isSending
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
              onPressed: _isSending ? null : _send,
              tooltip: 'Send',
            ),
          ],
        ),
      ),
    );
  }
}
