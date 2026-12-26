import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Keep the timer local to the clock, even while other players act.
class TurnClock extends StatefulWidget {
  const TurnClock(
      {super.key,
      required this.deadline,
      required this.seconds,
      this.size = 32});
  final int deadline;
  final int seconds;
  final double size;

  @override
  State<TurnClock> createState() => _TurnClockState();
}

class _TurnClockState extends State<TurnClock> with WidgetsBindingObserver {
  Timer? _timer;

  int get _left =>
      max(0, widget.deadline - DateTime.now().millisecondsSinceEpoch);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didUpdateWidget(TurnClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.deadline != oldWidget.deadline) _start();
  }

  void _start() {
    _timer?.cancel();
    if (_left == 0) return;
    _timer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (_left == 0) timer.cancel();
      setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
      setState(() {});
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final total = max(widget.seconds, 1);
    return RepaintBoundary(
        child: CountdownRing(
      progress: left / (total * 1000),
      secondsLeft: min(total, (left / 1000).ceil()),
      size: widget.size,
    ));
  }
}

class CountdownRing extends StatelessWidget {
  final double progress; // 1 -> 0
  final int secondsLeft;
  final double size;

  const CountdownRing({
    super.key,
    required this.progress,
    required this.secondsLeft,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final urgent = secondsLeft <= 5;
    final color = urgent ? const Color(0xFFE53935) : const Color(0xFFFFD54F);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _RingPainter(
              progress: progress.clamp(0.0, 1.0),
              color: color,
            ),
          ),
          Text(
            '$secondsLeft',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: size * 0.34,
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;

  _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 3;
    final bg = Paint()
      ..color = const Color(0x55FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final fg = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, bg);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -pi / 2,
      2 * pi * progress,
      false,
      fg,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
