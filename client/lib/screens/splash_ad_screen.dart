import 'dart:math' as math;

import 'package:flutter/material.dart';

const _duration = Duration(milliseconds: 3000);
const _gold = Color(0xFFFFD982);
const _ivory = Color(0xFFFFF2CB);
const _ink = Color(0xFF071C16);
const _ranks = ['10', 'J', 'Q', 'K', 'A'];

double _phase(double ms, double start, double length) =>
    ((ms - start) / length).clamp(0.0, 1.0);

/// One clock drives the deal, card turns and chips, even after a dropped frame.
class SplashAdScreen extends StatefulWidget {
  const SplashAdScreen({super.key, required this.onFinished});
  final VoidCallback onFinished;

  @override
  State<SplashAdScreen> createState() => _SplashAdScreenState();
}

class _SplashAdScreenState extends State<SplashAdScreen>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: _duration,
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
  bool _finished = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_finished) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _clock.stop();
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    } else if (!_clock.isAnimating) {
      _clock.forward();
    }
  }

  void _finish() {
    if (!mounted || _finished) return;
    _finished = true;
    _clock.stop();
    widget.onFinished();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _ink,
      body: Stack(fit: StackFit.expand, children: [
        const RepaintBoundary(child: CustomPaint(painter: _Felt())),
        SafeArea(
          child: FittedBox(
            child: SizedBox(
              width: 390,
              height: 520,
              child: AnimatedBuilder(
                animation: _clock,
                builder: (_, __) {
                  final ms = _clock.value * _duration.inMilliseconds;
                  final intro =
                      Curves.easeOutCubic.transform(_phase(ms, 0, 500));
                  final reveal =
                      Curves.easeOutCubic.transform(_phase(ms, 1590, 450));
                  return Stack(clipBehavior: Clip.none, children: [
                    Positioned.fill(
                        child: CustomPaint(painter: _Ornaments(ms))),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 70 + 12 * (1 - intro),
                      child: Transform.scale(
                        scale: .9 + .1 * intro,
                        child: Column(children: [
                          ShaderMask(
                            shaderCallback: (r) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0xFFC58E34),
                                _ivory,
                                _gold,
                                Color(0xFFCB8C35),
                                _ivory
                              ],
                              stops: [0, .28, .58, .78, 1],
                            ).createShader(r),
                            child: const Text('POK',
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                    fontFamily: 'serif',
                                    height: 1.1,
                                    fontSize: 88,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                    letterSpacing: 7)),
                          ),
                          const Text('德州扑克',
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                  color: _ivory,
                                  letterSpacing: 7,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                    for (var i = 0; i < 5; i++) _card(i, ms),
                    if (reveal > 0)
                      Positioned(
                        top: 329 + (1 - reveal) * 12,
                        left: 0,
                        right: 0,
                        child: Opacity(
                          opacity: reveal,
                          child: const Text('皇家同花顺',
                              textAlign: TextAlign.center,
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                  color: _gold,
                                  fontSize: 23,
                                  height: 1.4,
                                  letterSpacing: 4,
                                  fontWeight: FontWeight.bold,
                                  shadows: [
                                    Shadow(
                                        blurRadius: 12,
                                        color: Color(0x663E2100))
                                  ])),
                        ),
                      ),
                    Positioned.fill(child: CustomPaint(painter: _WinLight(ms))),
                  ]);
                },
              ),
            ),
          ),
        ),
        SafeArea(
            child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 12, top: 6),
            child: TextButton(
              onPressed: _finish,
              style: TextButton.styleFrom(
                foregroundColor: _ivory,
                backgroundColor: const Color(0xC00B211A),
                side: const BorderSide(color: Color(0x61C9A96B)),
                minimumSize: const Size(68, 34),
              ),
              child: const Text('跳过'),
            ),
          ),
        )),
      ]),
    );
  }

  // Swap the artwork edge-on. Each half uses the same perspective projection
  // so the pip and rank never appear mirrored.
  Widget _card(int index, double ms) {
    final deal =
        Curves.easeOutCubic.transform(_phase(ms, 55 + index * 72, 460));
    final turn = Curves.easeInOut.transform(_phase(ms, 625 + index * 165, 490));
    final front = turn >= .5;
    final lift = math.sin(math.pi * turn);
    final angle = (front ? turn - 1 : turn) * math.pi;
    final x = (index - 2) * (1 + 63 * deal);
    final y = 42 * (1 - deal) - 22 * math.sin(math.pi * deal) - 12 * lift;
    final shine = _phase(ms, 1630 + index * 80, 390);
    return Positioned(
      left: 166 + x,
      top: 220 + y,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, -.003)
          ..rotateZ((index - 2) * .065 * (1 - deal))
          ..rotateX(-.16 * lift)
          ..rotateY(angle),
        child: Semantics(
          label: front ? '红桃${_ranks[index]}' : '牌背',
          excludeSemantics: true,
          child: SizedBox(
            width: 58,
            height: 83,
            child: CustomPaint(
              painter: _CardPaint(front, lift),
              foregroundPainter: shine > 0 && shine < 1 ? _Glint(shine) : null,
              child: front
                  ? Padding(
                      padding: const EdgeInsets.only(left: 6, top: 3),
                      child: Text(_ranks[index],
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(
                              color: Color(0xFFBD173D),
                              height: 1.12,
                              fontWeight: FontWeight.w900,
                              fontSize: 29,
                              fontFamily: 'sans-serif')),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _Felt extends CustomPainter {
  const _Felt();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final w = math.min(size.width * .94, size.height * .76);
    final h = math.min(size.height * .91, w * 1.89);
    final bounds = Rect.fromCenter(center: center, width: w, height: h);
    final rim = RRect.fromRectAndRadius(bounds, Radius.circular(w / 2));
    final edge = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF946237),
          _gold,
          Color(0xFF936437),
          _ivory,
          Color(0xFF895830),
          Color(0xFFDFAE5A)
        ],
      ).createShader(bounds);
    canvas.drawShadow(Path()..addRRect(rim), Colors.black, 14, false);
    canvas.drawRRect(rim, edge);
    canvas.drawRRect(
        rim.deflate(2.5), Paint()..color = const Color(0xFF102A23));
    final felt = rim.deflate(11);
    canvas.drawRRect(
        felt,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0, -.04),
            radius: 1.02,
            colors: [Color(0xFF207451), Color(0xFF0A4736), Color(0xFF06231E)],
          ).createShader(bounds));
    canvas.drawRRect(
        rim.deflate(17),
        Paint()
          ..color = const Color(0x66E5C373)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .75);
    // A single cached layer for the fine diagonal weave, independent of the clock.
    canvas.save();
    canvas.clipRRect(felt);
    final thread = Paint()
      ..color = const Color(0x0CFFDBA5)
      ..strokeWidth = .5;
    for (var x = bounds.left - h; x < bounds.right; x += 4) {
      canvas.drawLine(
          Offset(x, bounds.bottom), Offset(x + h, bounds.top), thread);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Felt oldDelegate) => false;
}

// Cut the heart and spade from the same outline so the suits are consistent
// even on devices that replace Unicode card symbols with colored emoji.
void _suit(Canvas canvas, Offset at, double width, Paint paint,
    {bool spade = false}) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(width, spade ? -width : width);
  canvas.drawPath(
      Path()
        ..moveTo(0, .46)
        ..cubicTo(-.12, .31, -.5, .11, -.5, -.15)
        ..cubicTo(-.5, -.45, -.18, -.55, 0, -.29)
        ..cubicTo(.18, -.55, .5, -.45, .5, -.15)
        ..cubicTo(.5, .11, .12, .31, 0, .46)
        ..close(),
      paint);
  if (spade) {
    canvas.drawPath(
        Path()
          ..moveTo(-.04, -.19)
          ..quadraticBezierTo(-.04, -.47, -.22, -.56)
          ..lineTo(.22, -.56)
          ..quadraticBezierTo(.04, -.47, .04, -.19)
          ..close(),
        paint);
  }
  canvas.restore();
}

class _CardPaint extends CustomPainter {
  const _CardPaint(this.front, this.lift);
  final bool front;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final card = RRect.fromRectAndRadius(area, const Radius.circular(7));
    canvas.drawRRect(
        card.shift(Offset(0, 3 + 7 * lift)),
        Paint()
          ..color = const Color(0x68000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2 + 3 * lift));
    canvas.drawRRect(
        card, Paint()..color = front ? _gold : const Color(0xFFD2AD66));
    final face = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: front
            ? const [Colors.white, Color(0xFFFFF3DD)]
            : const [Color(0xFF2C5368), Color(0xFF081927)],
      ).createShader(area);
    canvas.drawRRect(card.deflate(1.8), face);
    if (front) {
      _suit(canvas, const Offset(38, 61), 26,
          Paint()..color = const Color(0xFFC31B40));
    } else {
      canvas.drawRRect(
          card.deflate(5),
          Paint()
            ..color = const Color(0xFFBAA060)
            ..style = PaintingStyle.stroke);
      final center = area.center;
      _suit(canvas, center, 22, Paint()..color = _gold, spade: true);
      for (final dy in [-23.0, 23.0]) {
        canvas.drawCircle(center.translate(0, dy), 1.8, Paint()..color = _gold);
      }
    }
    if (lift > .01) {
      canvas.drawRRect(
          card, Paint()..color = Colors.black.withValues(alpha: lift * .19));
    }
  }

  @override
  bool shouldRepaint(_CardPaint old) => old.front != front || old.lift != lift;
}

class _Glint extends CustomPainter {
  const _Glint(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final light = const LinearGradient(
      begin: Alignment(-1, .35),
      end: Alignment(1, -.35),
      colors: [Color(0x00FFFFFF), Color(0xCCFFFDDC), Color(0x00FFFFFF)],
    ).createShader(rect.shift(Offset((t - .5) * 150, 0)));
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(7)),
        Paint()..shader = light);
  }

  @override
  bool shouldRepaint(_Glint old) => old.t != t;
}

class _Ornaments extends CustomPainter {
  const _Ornaments(this.ms);
  final double ms;

  @override
  void paint(Canvas canvas, Size size) {
    final metal = Paint()..color = _gold;
    _suit(canvas, const Offset(195, 49), 35, metal, spade: true);
    final intro = Curves.easeOut.transform(_phase(ms, 0, 510));
    final win = Curves.easeOut.transform(_phase(ms, 1600, 560));
    for (final side in [-1, 1]) {
      void line(double y, double left, double length, double amount) {
        if (amount == 0) return;
        final from = Offset(195 + left * side, y);
        canvas.drawLine(
            from,
            from.translate(side * length * amount, 0),
            Paint()
              ..color = _gold.withValues(alpha: .75 * amount)
              ..strokeWidth = 1);
        canvas.drawCircle(from, 2 * amount, metal);
      }

      line(51, 32, 43, intro);
      line(345, 83, 45, win);
    }
    // Chips travel in an arc and land one by one in three offset piles.
    for (final (x, count, color, start) in const [
      (151.0, 3, Color(0xFF207B71), 560),
      (239.0, 4, Color(0xFFB6273B), 830),
      (195.0, 6, Color(0xFF152F48), 1120),
    ]) {
      for (var i = 0; i < count; i++) {
        final t = _phase(ms, start + 80.0 * i, 460);
        if (t == 0) break;
        final arc = math.sin(t * math.pi);
        final side = x < 195 || (x == 195 && i.isEven) ? -1 : 1;
        final dx = x + side * 270 * math.pow(1 - t, 2);
        final dy = (x == 195 ? 444 : 424) - i * 5 - 36 * arc;
        canvas.save();
        canvas.translate(dx.toDouble(), dy);
        canvas.scale(1, .56 + .3 * arc);
        canvas.rotate((1 - t) * math.pi * side + i * .15);
        _chip(canvas, color);
        canvas.restore();
      }
    }
  }

  void _chip(Canvas canvas, Color color) {
    final paint = Paint()..color = _ink;
    canvas.drawCircle(Offset.zero, 25, paint);
    canvas.drawCircle(Offset.zero, 23.5, paint..color = color);
    canvas.drawCircle(
        Offset.zero,
        16,
        paint
          ..color = _gold
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    const rect = Rect.fromLTWH(-20, -20, 40, 40);
    for (var n = 0; n < 8; n++) {
      canvas.drawArc(
          rect,
          n * math.pi / 4,
          .33,
          false,
          paint
            ..strokeWidth = 6
            ..color = _ivory);
    }
    _suit(
        canvas,
        Offset.zero,
        16,
        paint
          ..style = PaintingStyle.fill
          ..color = _gold,
        spade: true);
  }

  @override
  bool shouldRepaint(_Ornaments old) => old.ms != ms;
}

class _WinLight extends CustomPainter {
  const _WinLight(this.ms);
  final double ms;

  @override
  void paint(Canvas canvas, Size size) {
    if (ms < 1600 || ms > 2700) return;
    final glow = Paint();
    final light = Paint();
    for (var i = 0; i < 14; i++) {
      final t = _phase(ms, 1600 + 44.0 * i, 490);
      if (t == 0 || t == 1) continue;
      final amplitude = math.sin(math.pi * t);
      final at = Offset(47 + i * 22.6, (i.isEven ? 222 : 310) - 14 * t);
      final radius = (i % 3 == 0 ? 9 : 5) * amplitude;
      glow.shader =
          const RadialGradient(colors: [Color(0x99FFCF60), Color(0x00FFCA4C)])
              .createShader(Rect.fromCircle(center: at, radius: radius * 2.8));
      canvas.drawCircle(at, radius * 2.8, glow);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(.5 * (1 - t));
      canvas.scale(radius);
      canvas.drawPath(
          Path()
            ..moveTo(0, -1.3)
            ..quadraticBezierTo(.08, -.08, 1, 0)
            ..quadraticBezierTo(.08, .08, 0, 1.3)
            ..quadraticBezierTo(-.08, .08, -1, 0)
            ..quadraticBezierTo(-.08, -.08, 0, -1.3)
            ..close(),
          light..color = _ivory);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_WinLight old) => old.ms != ms;
}
