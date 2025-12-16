import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Large PTT (Push-To-Talk) button widget
class PttButton extends StatefulWidget {
  final bool enabled;
  final bool isTransmitting;
  final VoidCallback onPttDown;
  final VoidCallback onPttUp;

  const PttButton({
    super.key,
    required this.enabled,
    required this.isTransmitting,
    required this.onPttDown,
    required this.onPttUp,
  });

  @override
  State<PttButton> createState() => _PttButtonState();
}

class _PttButtonState extends State<PttButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.95).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _onTapDown(TapDownDetails details) {
    if (!widget.enabled) return;
    _animationController.forward();
    HapticFeedback.heavyImpact();
    widget.onPttDown();
  }

  void _onTapUp(TapUpDetails details) {
    if (!widget.enabled) return;
    _animationController.reverse();
    HapticFeedback.lightImpact();
    widget.onPttUp();
  }

  void _onTapCancel() {
    if (!widget.enabled) return;
    _animationController.reverse();
    widget.onPttUp();
  }

  @override
  Widget build(BuildContext context) {
    final Color buttonColor;
    if (!widget.enabled) {
      buttonColor = Colors.grey;
    } else if (widget.isTransmitting) {
      buttonColor = Colors.red;
    } else {
      buttonColor = Colors.green;
    }

    return GestureDetector(
      onTapDown: _onTapDown,
      onTapUp: _onTapUp,
      onTapCancel: _onTapCancel,
      child: AnimatedBuilder(
        animation: _scaleAnimation,
        builder: (context, child) {
          return Transform.scale(
            scale: _scaleAnimation.value,
            child: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: buttonColor,
                boxShadow: [
                  BoxShadow(
                    color: buttonColor.withOpacity(0.5),
                    blurRadius: widget.isTransmitting ? 20 : 10,
                    spreadRadius: widget.isTransmitting ? 5 : 2,
                  ),
                ],
              ),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.isTransmitting ? Icons.mic : Icons.mic_none,
                      size: 48,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.isTransmitting ? 'TX' : 'PTT',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
