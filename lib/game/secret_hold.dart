import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

/// Raw-pointer long press (no gesture arena, so it never competes with taps).
/// Fires [onComplete] once after the pointer has stayed down for [duration] without moving more than [slop];
/// lifting, cancelling or moving past the slop disarms it. A light haptic marks completion.
class SecretHold extends StatefulWidget {
  const SecretHold({
    super.key,
    required this.onComplete,
    this.duration = const Duration(seconds: 3),
    this.slop = 18,
    this.child,
  });

  final VoidCallback onComplete;
  final Duration duration;
  final double slop;
  final Widget? child;

  @override
  State<SecretHold> createState() => _SecretHoldState();
}

class _SecretHoldState extends State<SecretHold> {
  Timer? _timer;
  int? _pointer;
  Offset _origin = Offset.zero;

  void _disarm() {
    _timer?.cancel();
    _timer = null;
    _pointer = null;
  }

  void _down(PointerDownEvent e) {
    if (_pointer != null) {
      _disarm(); // a second finger is never the secret gesture
      return;
    }
    _pointer = e.pointer;
    _origin = e.localPosition;
    _timer = Timer(widget.duration, () {
      _timer = null;
      _pointer = null;
      HapticFeedback.lightImpact();
      widget.onComplete();
    });
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer == _pointer &&
        (e.localPosition - _origin).distance > widget.slop) {
      _disarm();
    }
  }

  void _end(PointerEvent e) {
    if (e.pointer == _pointer) {
      _disarm();
    }
  }

  @override
  void dispose() {
    _disarm();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      child: widget.child ?? const SizedBox.expand(),
    );
  }
}
