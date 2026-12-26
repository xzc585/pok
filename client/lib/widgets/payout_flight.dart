import 'dart:math' as math;

import 'package:flutter/material.dart';

typedef SeatPayout = ({Rect bounds, int amount});

/// The parent keys this layer by room and hand. Server refreshes can update
/// the layout, but never restart an award or queue another one.
class PayoutFlight extends StatefulWidget {
  const PayoutFlight({
    super.key,
    required this.origin,
    required this.payouts,
  });

  final Offset origin;
  final Map<int, SeatPayout> payouts;

  @override
  State<PayoutFlight> createState() => _PayoutFlightState();
}

class _PayoutFlightState extends State<PayoutFlight>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1080),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(() {});
    });
  bool _reduced = false;
  bool _consumed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(covariant PayoutFlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.payouts.isEmpty) {
      if (_consumed) _clock.stop();
      return;
    }
    if (_reduced) {
      if (_consumed) _clock.stop();
      _consumed = true;
    } else if (!_consumed) {
      _consumed = true;
      _clock.forward();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_consumed || _reduced || !_clock.isAnimating) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
            CustomPaint(
              painter: _Chips(_clock, widget.origin, widget.payouts),
            ),
            for (final award in widget.payouts.values)
              Positioned.fromRect(
                rect: award.bounds,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedBuilder(
                    animation: _clock,
                    builder: (_, child) {
                      final t = _clock.value;
                      final enter =
                          Curves.easeOut.transform(_phase(t, .48, .15));
                      final fade = 1 - _phase(t, .81, .19);
                      return Opacity(
                        opacity: enter * fade,
                        child: Transform.scale(
                          scale: .76 + .24 * enter,
                          child: child,
                        ),
                      );
                    },
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFDA81),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFFF2B3)),
                          boxShadow: const [
                            BoxShadow(color: Colors.black54, blurRadius: 6)
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 3),
                          child: Text(
                            '分得 ${award.amount}',
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(
                              color: Color(0xFF33240A),
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

double _phase(double t, double start, double length) =>
    ((t - start) / length).clamp(0.0, 1.0);

/// Three chips per seat, regardless of pot count. All motion is driven by a
/// single ticker. Only this overlay repaints while the chips are in flight.
class _Chips extends CustomPainter {
  _Chips(this.clock, this.origin, this.payouts) : super(repaint: clock);

  final Animation<double> clock;
  final Offset origin;
  final Map<int, SeatPayout> payouts;

  static const _colors = [
    Color(0xFFCD3951),
    Color(0xFF168270),
    Color(0xFFF0A426)
  ];
  static const _disk = Rect.fromLTWH(-10, -10, 20, 20);

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    if (t <= 0 || t > .82) return;
    final paint = Paint();
    final scale = (size.shortestSide / 320).clamp(.55, 1.1);
    for (final award in payouts.values) {
      final goal = award.bounds.center;
      final delta = goal - origin;
      final lift = math.min(46.0, delta.distance * .28);
      final sign = delta.dx < 0 ? -1.0 : 1.0;
      for (var i = 0; i < 3; i++) {
        final u = _phase(t, .045 + .068 * i, .42);
        if (u <= 0 || u >= 1) continue;
        final arc = 4 * u * (1 - u);
        final pos =
            origin + delta * u + Offset(sign * (12 + (i - 1) * 7), -lift) * arc;
        final radius = scale * math.min(1.0, math.min(u, 1 - u) * 7);
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.scale(radius, radius * (.73 + .25 * arc));
        canvas.drawCircle(
            const Offset(0, 3), 11, paint..color = Colors.black45);
        canvas.drawCircle(
            const Offset(0, 2), 10, paint..color = const Color(0xFF74451D));
        canvas.rotate(sign * u * math.pi);
        canvas.drawCircle(Offset.zero, 10, paint..color = _colors[i]);
        paint.color = const Color(0xFFFFF1C1);
        for (var j = 0; j < 8; j++) {
          canvas.drawArc(_disk, j * math.pi / 4, .31, true, paint);
        }
        canvas.drawCircle(Offset.zero, 7, paint..color = _colors[i]);
        canvas.drawCircle(
            Offset.zero, 5, paint..color = const Color(0xFFFFEDAD));
        canvas.drawRect(
            const Rect.fromLTWH(-2, -2, 4, 4), paint..color = _colors[i]);
        canvas.restore();
      }
      final pulse = _phase(t, .45, .37);
      if (pulse == 0 || pulse == 1) continue;
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale
        ..color = const Color(0xFFFFD264).withValues(alpha: 1 - pulse);
      canvas.drawCircle(goal, (12 + 28 * pulse) * scale, paint);
      paint.style = PaintingStyle.fill;
    }
  }

  @override
  bool shouldRepaint(_Chips old) =>
      old.clock != clock || old.origin != origin || old.payouts != payouts;
}
