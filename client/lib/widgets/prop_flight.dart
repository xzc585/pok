import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/game_models.dart';
import 'prop_icon.dart';

/// Render only inside the felt. No hit testing, timers or table-wide repaints.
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
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
  bool _finished = false;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _play();
  }

  @override
  void didUpdateWidget(covariant PropFlightOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event != widget.event) {
      _clock.reset();
      _finished = false;
      _play();
    }
  }

  void _play() {
    if (_finished) return;
    if (_reduced) {
      _clock.stop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _reduced) _finish();
      });
    } else if (!_clock.isAnimating) {
      _clock.forward();
    }
  }

  void _finish() {
    if (_finished || !mounted) return;
    _finished = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_reduced) return const SizedBox.shrink();
    final prop = widget.event.prop;
    final color = switch (prop) {
      'egg' => const Color(0xFFFFEDA5),
      'tomato' => const Color(0xFFFF6458),
      'flower' => const Color(0xFFFF93D1),
      'clap' => const Color(0xFF74EAD2),
      'beer' => const Color(0xFFFFB52E),
      'brick' => const Color(0xFFDA886C),
      _ => Colors.white,
    };
    return IgnorePointer(
      child: RepaintBoundary(
        child: ClipRect(
          child: LayoutBuilder(builder: (context, constraints) {
            final size = constraints.biggest;
            if (!size.isFinite || size.isEmpty) return const SizedBox.shrink();
            final path = _Trajectory(size, widget.from, widget.to);
            return CustomPaint(
              painter: _ImpactPainter(_clock, path, color, prop),
              child: Center(
                child: AnimatedBuilder(
                  animation: _clock,
                  child: PropIcon(prop, size: 34),
                  builder: (_, child) {
                    final flight = _flight(_clock.value);
                    final hit = _impact(_clock.value);
                    final angle = prop == 'beer' || prop == 'clap'
                        ? math.sin(2 * math.pi * flight) * .33
                        : 2 * math.pi * flight;
                    return Transform.translate(
                      offset: path.at(flight) - size.center(Offset.zero),
                      child: Transform.rotate(
                        angle: angle * path.direction,
                        child: Transform.scale(
                          scale: 1 +
                              .18 * math.sin(flight * math.pi) +
                              .26 * math.sin(hit * math.pi),
                          child: Opacity(opacity: 1 - hit, child: child),
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

double _flight(double t) => (t * 1.5).clamp(0.0, 1.0);
double _impact(double t) => (t * 3 - 2).clamp(0.0, 1.0);

/// seatAlignment describes a seat's direction. Match the actual centers of
/// TableFelt's six boxes, independent of the emoji size and the action bar.
Offset _seatCenter(Alignment seat, Size size) {
  final w = size.width;
  final h = size.height;
  final middle = seat.x == 0 && seat.y.abs() == .92;
  final side = seat.x.abs() == .92 && seat.y.abs() == .45;
  if (!middle && !side) return seat.alongSize(size);
  final board = math.min(128.0, h * .33);
  final height = math.min(125.0, (h - board) * .45);
  final sideInset = 4 + math.min(139.0, w * .306) / 2;
  final gap = middle ? 2.0 : (h - board - height * 2) * .47;
  final x = middle
      ? w / 2
      : seat.x < 0
          ? sideInset
          : w - sideInset;
  final y = gap + height / 2;
  return Offset(x, seat.y < 0 ? y : h - y);
}

class _Trajectory {
  _Trajectory(Size size, Alignment from, Alignment to)
      : start = _seatCenter(from, size),
        end = _seatCenter(to, size) {
    final delta = end - start;
    direction = delta.dx < 0 ? -1 : 1;
    final lift = math.min(70.0, delta.distance * .25);
    // Keep the crest inside the felt. Vertical throws bend slightly inward.
    final headroom = math.max(0.0, math.min(start.dy, end.dy) - 20);
    final bend = math.min(22.0, delta.dy.abs() * .09) *
        (start.dx < size.width / 2 ? 1.0 : -1.0);
    arc = Offset(bend, -math.min(lift, headroom));
  }

  final Offset start;
  final Offset end;
  late final double direction;
  late final Offset arc;

  Offset at(double t) => Offset.lerp(start, end, t)! + arc * (4 * t * (1 - t));
}

class _ImpactPainter extends CustomPainter {
  _ImpactPainter(this.clock, this.path, this.color, this.prop)
      : super(repaint: clock);
  final Animation<double> clock;
  final _Trajectory path;
  final Color color;
  final String prop;

  // The same deterministic rays are reused by every frame and event.
  static final _rays = List.generate(10,
      (i) => Offset.fromDirection(math.pi * i / 5 + .12, 28.0 + (i * 7 % 17)));

  @override
  void paint(Canvas canvas, Size size) {
    if (clock.isCompleted) return;
    final t = _flight(clock.value);
    final hit = _impact(clock.value);
    final paint = Paint();
    final position = path.at(t);
    if (hit == 0) {
      // Sample the real ballistic path so the tail always follows the token.
      for (var i = 6; i > 0; i--) {
        final earlier = t - .023 * i;
        if (earlier < 0) continue;
        paint.color = color.withValues(alpha: .8 - .11 * i);
        canvas.drawCircle(path.at(earlier), 6.5 - .8 * i, paint);
      }
      paint.color = const Color(0xCF0A211B);
      canvas.drawCircle(position, 18, paint);
      paint
        ..style = PaintingStyle.stroke
        ..color = color
        ..strokeWidth = 1.8;
      canvas.drawCircle(position, 18, paint);
      return;
    }

    final spread = 1 - (1 - hit) * (1 - hit);
    final fade = 1 - hit;
    paint
      ..style = PaintingStyle.stroke
      ..color = color.withValues(alpha: fade * .8)
      ..strokeWidth = 2.4 * fade;
    canvas.drawCircle(position, 11 + 23 * spread, paint);
    for (var i = 0; i < _rays.length; i++) {
      final ray = _rays[i];
      final p = position +
          ray * spread +
          Offset(0, (prop == 'beer' ? -16 : 14) * hit * hit);
      paint
        ..color = (i % 4 == 0 ? Colors.white : color).withValues(alpha: fade)
        ..style = PaintingStyle.fill;
      final radius = (2.3 + (i % 3) * .7) * fade;
      switch (prop) {
        case 'clap':
          paint
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2 * fade;
          canvas.drawLine(p, p + ray * (.24 * fade), paint);
        case 'beer':
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * fade;
          canvas.drawCircle(p, radius, paint);
        case 'brick':
          canvas.drawRect(
              Rect.fromCenter(
                  center: p, width: radius * 2.7, height: radius * 1.5),
              paint);
        case 'flower':
          canvas.drawOval(
              Rect.fromCenter(
                  center: p, width: radius * 1.6, height: radius * 3),
              paint);
        default:
          canvas.drawCircle(p, radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_ImpactPainter old) =>
      path.start != old.path.start ||
      path.end != old.path.end ||
      old.clock != clock ||
      prop != old.prop;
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
