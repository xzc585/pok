import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/game_models.dart';

/// A separate key per deal keeps chat, timer and network updates from replaying it.
class PlayingCardWidget extends StatelessWidget {
  final CardModel? card;
  final double width;
  final bool faceDown;
  final bool highlighted;
  final int order;

  const PlayingCardWidget({
    super.key,
    this.card,
    this.width = 52,
    this.faceDown = false,
    this.highlighted = false,
    this.order = 0,
  });

  @override
  Widget build(BuildContext context) {
    final shown = faceDown ? null : card;
    final face = _CardFace(
        width: width, card: shown, highlighted: highlighted && shown != null);
    if (shown == null || MediaQuery.disableAnimationsOf(context)) return face;
    final delay = order.clamp(0, 4) * 48;
    return TweenAnimationBuilder<double>(
      key: ValueKey((shown.rank, shown.suit)),
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 280 + delay),
      child: face,
      builder: (context, value, child) {
        final t = ((value * (280 + delay) - delay) / 280).clamp(0.0, 1.0);
        if (t == 1) return child!;
        final angle = math.pi * (t < .5 ? t : t - 1);
        return Transform.translate(
          offset: Offset(0, -6 * math.sin(math.pi * t)),
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, .002)
              ..rotateY(angle),
            child: t < .5 ? _CardFace(width: width) : child,
          ),
        );
      },
    );
  }
}

class _CardFace extends StatelessWidget {
  const _CardFace({required this.width, this.card, this.highlighted = false});
  final double width;
  final CardModel? card;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final c = card;
    final color =
        c?.isRed == true ? const Color(0xFFBC2440) : const Color(0xFF172229);
    const gold = Color(0xFFFFD46E);
    final radius = BorderRadius.circular(width * .13);
    return Semantics(
      label: c == null
          ? '牌背'
          : '${c.suitSymbol}${c.label}${highlighted ? '，最佳五张' : ''}',
      excludeSemantics: true,
      child: Container(
        width: width,
        height: width * 1.42,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: c == null ? const Color(0xFF132A39) : const Color(0xFFFFFCF4),
          border: Border.all(
              color: highlighted
                  ? gold
                  : c == null
                      ? const Color(0xFFAE9152)
                      : const Color(0xFFD5D8C9),
              width: highlighted ? 2 : 1),
          boxShadow: [
            const BoxShadow(
                color: Color(0x55000000), blurRadius: 3, offset: Offset(0, 2)),
            if (highlighted)
              const BoxShadow(color: Color(0x77FFCF54), blurRadius: 6),
          ],
        ),
        child: FittedBox(
          child: SizedBox(
            width: 40,
            height: 57,
            child: c == null
                ? Container(
                    margin: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      border:
                          Border.all(color: const Color(0xFFA3884F), width: 1),
                      gradient: const LinearGradient(
                          colors: [Color(0xFF27495D), Color(0xFF0D1F2D)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight),
                    ),
                    alignment: Alignment.center,
                    child: const Text('♠',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(color: gold, fontSize: 22)),
                  )
                : Stack(children: [
                    Positioned(
                        left: 3,
                        top: 1,
                        child: Text(c.label,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                fontFamily: 'sans-serif',
                                fontWeight: FontWeight.w900,
                                color: color,
                                fontSize: 21,
                                height: 1.1))),
                    Positioned(
                        right: 3,
                        bottom: 1,
                        child: Text(c.suitSymbol,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                color: color, fontSize: 27, height: 1.15))),
                  ]),
          ),
        ),
      ),
    );
  }
}
