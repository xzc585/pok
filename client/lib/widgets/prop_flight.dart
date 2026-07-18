import 'dart:math';

import 'package:flutter/material.dart';

import '../models/game_models.dart';

class PropFlightOverlay extends StatefulWidget {
  final PropEvent event;
  final Alignment from;
  final Alignment to;
  final VoidCallback onDone;

  const PropFlightOverlay({
    super.key,
    required this.event,
    required this.from,
    required this.to,
    required this.onDone,
  });

  @override
  State<PropFlightOverlay> createState() => _PropFlightOverlayState();
}

class _PropFlightOverlayState extends State<PropFlightOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final Animation<double> _t;
  late final Animation<double> _spin;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _t = CurvedAnimation(parent: _c, curve: Curves.easeInOutCubic);
    _spin = Tween(begin: 0.0, end: pi * 3).animate(_t);
    _scale = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.6, end: 1.3), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.4), weight: 30),
    ]).animate(_t);
    _c.forward().whenComplete(widget.onDone);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  IconData get _icon {
    switch (widget.event.prop) {
      case 'egg':
        return Icons.egg;
      case 'tomato':
        return Icons.spa;
      case 'flower':
        return Icons.local_florist;
      case 'clap':
        return Icons.front_hand;
      case 'beer':
        return Icons.sports_bar;
      case 'brick':
        return Icons.square;
      default:
        return Icons.celebration;
    }
  }

  Color get _color {
    switch (widget.event.prop) {
      case 'egg':
        return const Color(0xFFF4D03F);
      case 'tomato':
        return const Color(0xFFE53935);
      case 'flower':
        return const Color(0xFFEC407A);
      case 'clap':
        return const Color(0xFFFFB74D);
      case 'beer':
        return const Color(0xFFFFCA28);
      case 'brick':
        return const Color(0xFF8D6E63);
      default:
        return Colors.white;
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final Alignment a = Alignment.lerp(widget.from, widget.to, _t.value)!;
          // slight arc
          final arc = sin(_t.value * pi) * 0.25;
          final pos = Alignment(a.x, a.y - arc);
          return Align(
            alignment: pos,
            child: Transform.rotate(
              angle: _spin.value,
              child: Transform.scale(
                scale: _scale.value,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.92),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: _color.withValues(alpha: 0.5),
                        blurRadius: 12,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Icon(_icon, color: Colors.white, size: 32),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

Alignment seatAlignment(int seat, int yourSeat, int maxSeats) {
  final base = <Alignment>[
    const Alignment(0, 0.92),
    const Alignment(-0.92, 0.45),
    const Alignment(-0.92, -0.45),
    const Alignment(0, -0.92),
    const Alignment(0.92, -0.45),
    const Alignment(0.92, 0.45),
  ];
  final idx = (seat - yourSeat + maxSeats) % maxSeats;
  return base[idx.clamp(0, base.length - 1)];
}
