import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/game_models.dart';
import '../models/hand_strength.dart';
import 'payout_flight.dart';
import 'playing_card.dart';

const _boardSize = Size(258, 126);
const _potHeight = 28.0;

/// Keep the board and the six seats in separate bands, including on short screens.
class TableFelt extends StatelessWidget {
  const TableFelt({
    super.key,
    required this.room,
    required this.hand,
    required this.seatBuilder,
    required this.bubbles,
    this.result,
  });

  final RoomState room;
  final HandStrength? hand;
  final HandResult? result;
  final Widget Function(SeatModel seat) seatBuilder;
  final Map<int, String> bubbles;

  HandResult? get _settlement {
    final r = result;
    if (r == null ||
        room.phase != 'hand_over' ||
        room.roomCode != r.roomCode ||
        (r.handNumber != null && r.handNumber != room.handNumber) ||
        room.communityCards.length != r.communityCards.length) {
      return null;
    }
    for (var i = 0; i < r.communityCards.length; i++) {
      final card = room.communityCards[i];
      final other = r.communityCards[i];
      if (card.rank != other.rank || card.suit != other.suit) return null;
    }
    return r;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      if (h <= 0 || w <= 0) return const SizedBox.shrink();
      final boardHeight = math.min(128.0, h * .33);
      final seatHeight = math.min(125.0, (h - boardHeight) * .45);
      final sideGap = (h - boardHeight - 2 * seatHeight) / 2;
      final seatWidth = math.min(139.0, w * .306);
      final centerWidth = math.min(170.0, w * .355);
      Rect rect(SeatModel seat) {
        final index = (seat.seat - (room.yourSeat ?? 0)) % room.maxSeats;
        final middle = index == 0 || index == 3;
        final top = index == 2 || index == 3 || index == 4;
        final width = middle ? centerWidth : seatWidth;
        final x = middle
            ? (w - width) / 2
            : index < 3
                ? 4.0
                : w - width - 4;
        final gap = middle ? 2.0 : sideGap * .94;
        return Rect.fromLTWH(
            x, top ? gap : h - gap - seatHeight, width, seatHeight);
      }

      final result = _settlement;
      final payouts = <int, SeatPayout>{};
      if (result != null) {
        for (final winner in result.winners) {
          final target = room.seats
              .where((s) => s.seat == winner.seat && s.name == winner.name)
              .firstOrNull;
          if (target == null || winner.amount <= 0) continue;
          final sum = (payouts[target.seat]?.amount ?? 0) + winner.amount;
          payouts[target.seat] = (bounds: rect(target), amount: sum);
        }
      }

      // Match the board's BoxFit.contain and fixed-height top row exactly.
      final scale =
          math.min(w * .86 / _boardSize.width, boardHeight / _boardSize.height);
      final potCenter =
          Offset(w / 2, h / 2 - (_boardSize.height - _potHeight) * scale / 2);
      return Stack(children: [
        const Positioned.fill(
            child: RepaintBoundary(child: CustomPaint(painter: _Cloth()))),
        Positioned(
          top: (h - boardHeight) / 2,
          height: boardHeight,
          left: w * .07,
          right: w * .07,
          child: FittedBox(
              fit: BoxFit.contain,
              child: _Board(room: room, hand: hand, result: result)),
        ),
        for (final s in room.seats)
          Positioned.fromRect(
            key: ValueKey(s.seat),
            rect: rect(s),
            child: FittedBox(fit: BoxFit.scaleDown, child: seatBuilder(s)),
          ),
        if (room.phase == 'hand_over')
          Positioned.fill(
            key: ValueKey((room.roomCode, room.handNumber)),
            child: PayoutFlight(origin: potCenter, payouts: payouts),
          ),
        for (final s in room.seats)
          if (bubbles.containsKey(s.seat))
            Positioned(
              key: ValueKey((s.seat, bubbles[s.seat])),
              left: (rect(s).center.dx - 61).clamp(4.0, math.max(4.0, w - 126)),
              top: rect(s).center.dy > h / 2
                  ? rect(s).top - 12
                  : rect(s).bottom - 24,
              width: 122,
              child: IgnorePointer(
                  child: Center(
                      child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3D4),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(blurRadius: 6, color: Colors.black38)
                  ],
                ),
                child: Text(bubbles[s.seat]!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF172821),
                        fontWeight: FontWeight.w600)),
              ))),
            ),
      ]);
    });
  }
}

class _Board extends StatelessWidget {
  const _Board({required this.room, required this.hand, required this.result});
  final RoomState room;
  final HandStrength? hand;
  final HandResult? result;

  @override
  Widget build(BuildContext context) {
    final waiting = room.phase == 'waiting';
    final amount = result?.pot ?? room.pot;
    final reduced = MediaQuery.disableAnimationsOf(context);
    const gold = Color(0xFFFFDC8D);
    return SizedBox(
      width: _boardSize.width,
      height: _boardSize.height,
      child:
          Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        if (waiting)
          const Text('P O K',
              style: TextStyle(
                  color: gold,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4))
        else
          SizedBox(
              height: _potHeight,
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.toll_rounded, size: 17, color: gold),
                const SizedBox(width: 6),
                TweenAnimationBuilder<double>(
                  key: ValueKey(room.handNumber),
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 240),
                  tween: Tween(end: amount.toDouble()),
                  curve: Curves.easeOutCubic,
                  builder: (_, n, __) => Text('底池 ${n.round()}',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                          color: gold,
                          fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ])),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < 5; i++) ...[
            if (i > 0) const SizedBox(width: 5),
            if (i < room.communityCards.length)
              PlayingCardWidget(
                key: ValueKey((room.handNumber, i)),
                card: room.communityCards[i],
                width: 45,
                highlighted: hand?.contains(room.communityCards[i]) ?? false,
                order: i < 3 ? i : 0,
              )
            else
              Container(
                width: 45,
                height: 64,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: const Color(0x1911251B),
                  border: Border.all(color: const Color(0x41CAECD5)),
                ),
                alignment: Alignment.center,
                child: const Text('♠',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(color: Color(0x33D3EBC8), fontSize: 24)),
              ),
          ],
        ]),
        AnimatedSwitcher(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 190),
          child: Text(
            waiting
                ? '等待开局   ·   ${room.seats.length} / ${room.maxSeats} 席'
                : hand != null
                    ? '我的牌型   ${hand!.label}'
                    : room.isSpectator
                        ? '观战中'
                        : '第 ${room.handNumber} 手',
            key: ValueKey(hand?.label),
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
                color: Color(0xFFFFE9B9),
                fontSize: 15,
                fontWeight: FontWeight.w700),
          ),
        ),
      ]),
    );
  }
}

class _Cloth extends CustomPainter {
  const _Cloth();
  @override
  void paint(Canvas canvas, Size size) {
    final frame = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: size.width * .88,
        height: size.height * .88);
    RRect ring(double inset) => RRect.fromRectAndRadius(
        frame.deflate(inset), Radius.circular(frame.shortestSide / 2));
    canvas.drawShadow(Path()..addRRect(ring(0)), Colors.black, 10, false);
    canvas.drawRRect(
        ring(0),
        Paint()
          ..shader = const LinearGradient(
            colors: [
              Color(0xFF94753B),
              Color(0xFFFFD587),
              Color(0xFF704725),
              Color(0xFFBE9C57)
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(frame));
    canvas.drawRRect(ring(3), Paint()..color = const Color(0xFF142A24));
    canvas.drawRRect(
        ring(11),
        Paint()
          ..shader = const RadialGradient(
            radius: .75,
            colors: [Color(0xFF26785A), Color(0xFF12523D), Color(0xFF0C342A)],
          ).createShader(frame));
    canvas.drawRRect(
        ring(18),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x47EFCD8C));
  }

  @override
  bool shouldRepaint(_Cloth oldDelegate) => false;
}
