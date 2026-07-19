import 'dart:math';

import 'package:flutter/material.dart';

import '../models/game_models.dart';

/// 道具飞行动画（对齐 H5：抛物线 + 旋转 + 命中爆开）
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
    with TickerProviderStateMixin {
  late final AnimationController _fly;
  late final AnimationController _hit;
  late final Animation<double> _t;
  late final Animation<double> _spin;
  late final Animation<double> _scale;
  late final Animation<double> _arc;
  late final Animation<double> _hitScale;
  late final Animation<double> _hitOpacity;

  @override
  void initState() {
    super.initState();
    _fly = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _hit = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );

    _t = CurvedAnimation(parent: _fly, curve: Curves.easeInOutCubic);
    _spin = Tween(begin: 0.0, end: pi * 3).animate(_t);
    _scale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.7, end: 1.25), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.25, end: 1.15), weight: 60),
    ]).animate(_t);
    // 抛物线抬升（与 H5 translateY(-90rpx) 类似）
    _arc = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.28), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 0.28, end: 0.0), weight: 60),
    ]).animate(_t);

    _hitScale = Tween(begin: 0.4, end: 1.7).animate(
      CurvedAnimation(parent: _hit, curve: Curves.easeOut),
    );
    _hitOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.0), weight: 70),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
    ]).animate(_hit);

    _fly.forward().whenComplete(() {
      if (!mounted) return;
      _hit.forward().whenComplete(widget.onDone);
    });
  }

  @override
  void dispose() {
    _fly.dispose();
    _hit.dispose();
    super.dispose();
  }

  String get _emoji {
    switch (widget.event.prop) {
      case 'egg':
        return '🥚';
      case 'tomato':
        return '🍅';
      case 'flower':
        return '🌸';
      case 'clap':
        return '👏';
      case 'beer':
        return '🍺';
      case 'brick':
        return '🧱';
      default:
        return '✨';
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
        animation: Listenable.merge([_fly, _hit]),
        builder: (context, _) {
          final Alignment a = Alignment.lerp(widget.from, widget.to, _t.value)!;
          final pos = Alignment(a.x, a.y - _arc.value);
          final flying = _fly.isAnimating || _fly.value < 1;
          final hitting = _hit.value > 0;

          return Stack(
            children: [
              if (flying || !hitting)
                Align(
                  alignment: pos,
                  child: Opacity(
                    opacity: hitting ? 0.15 : 1,
                    child: Transform.rotate(
                      angle: _spin.value,
                      child: Transform.scale(
                        scale: hitting ? 1.55 : _scale.value,
                        child: Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _color.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: _color.withValues(alpha: 0.5),
                                blurRadius: 14,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: Text(_emoji, style: const TextStyle(fontSize: 28)),
                        ),
                      ),
                    ),
                  ),
                ),
              if (hitting)
                Align(
                  alignment: widget.to,
                  child: Opacity(
                    opacity: _hitOpacity.value,
                    child: Transform.scale(
                      scale: _hitScale.value,
                      child: Text(_emoji, style: const TextStyle(fontSize: 40)),
                    ),
                  ),
                ),
            ],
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
