import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Keep table reactions legible on devices without a full color emoji font.
class PropIcon extends StatelessWidget {
  const PropIcon(this.prop, {super.key, this.size = 30});
  final String prop;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _Illustration(prop),
      );
}

class _Illustration extends CustomPainter {
  const _Illustration(this.prop);
  final String prop;
  @override
  bool shouldRepaint(_Illustration oldDelegate) => oldDelegate.prop != prop;

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 40, size.height / 40);
    final ink = Paint();
    void oval(double x, double y, double w, double h, int color) {
      c.drawOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h),
          ink..color = Color(color));
    }

    void path(Path p, int color) => c.drawPath(p, ink..color = Color(color));
    void box(double x, double y, double w, double h, double radius, int color) {
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
          ink..color = Color(color));
    }

    void line(double a, double b, double x, double y, double width, int color) {
      c.drawLine(
          Offset(a, b),
          Offset(x, y),
          Paint()
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..color = Color(color));
    }

    oval(20, 36, 28, 5, 0x44000A08);
    switch (prop) {
      case 'tomato':
        oval(20, 23, 35, 29, 0xFFAF2A2A);
        oval(20, 21, 34, 27, 0xFFFF5244);
        oval(18, 21, 26, 25, 0xFFFF6953);
        oval(13, 20, 6, 8, 0xFFFFAC84);
        path(
            Path()
              ..moveTo(20, 9)
              ..lineTo(30, 6)
              ..lineTo(25, 11)
              ..lineTo(33, 14)
              ..lineTo(23, 14)
              ..lineTo(20, 20)
              ..lineTo(18, 14)
              ..lineTo(8, 14)
              ..lineTo(15, 10)
              ..lineTo(10, 6)
              ..close(),
            0xFF53AF42);
        line(20, 11, 22, 4, 3, 0xFFB0E668);
      case 'egg':
        path(
            Path()
              ..moveTo(20, 2)
              ..cubicTo(33, 2, 43, 37, 20, 37)
              ..cubicTo(-3, 37, 7, 2, 20, 2),
            0xFFE0A664);
        path(
            Path()
              ..moveTo(20, 2)
              ..cubicTo(29, 2, 36, 32, 18, 32)
              ..cubicTo(-1, 32, 10, 2, 20, 2),
            0xFFFFDFAD);
        oval(15, 15, 5, 10, 0xFFFFF3D7);
        oval(25, 25, 2, 2, 0xFFF4BD81);
        oval(21, 27, 2, 2, 0xFFF4BD81);
      case 'brick':
        c.translate(20, 20);
        c.rotate(-.27);
        c.translate(-20, -20);
        path(
            Path()
              ..moveTo(2, 13)
              ..lineTo(10, 7)
              ..lineTo(38, 7)
              ..lineTo(31, 14)
              ..close(),
            0xFFFFB18B);
        path(
            Path()
              ..moveTo(31, 14)
              ..lineTo(38, 7)
              ..lineTo(38, 24)
              ..lineTo(31, 31)
              ..close(),
            0xFFAA412F);
        box(2, 13, 30, 18, 2, 0xFFFFE0BA);
        box(2, 13, 12, 8, 1, 0xFFF17751);
        box(16, 13, 16, 8, 1, 0xFFE96544);
        box(2, 23, 20, 8, 1, 0xFFDE543D);
        box(24, 23, 8, 8, 1, 0xFFEC6944);
        line(5, 15, 10, 15, 1.5, 0xFFFFAC86);
      case 'flower':
        c.translate(20, 20);
        for (var i = 0; i < 6; i++) {
          oval(0, -10, 14, 18, 0xFFFA75AC);
          oval(0, -12, 12, 12, 0xFFFFA7CF);
          oval(-2, -14, 4, 4, 0xFFFFDBE9);
          c.rotate(math.pi / 3);
        }
        oval(0, 0, 16, 16, 0xFFFFECA7);
        oval(0, 0, 11, 11, 0xFFFFAA3F);
        oval(-1, -2, 6, 5, 0xFFFFDA51);
      case 'beer':
        box(21, 12, 17, 19, 6, 0xFFFFE297);
        box(23, 16, 11, 11, 4, 0xFF50381B);
        box(5, 8, 23, 29, 5, 0xFFFFE8AB);
        box(7, 9, 19, 24, 3, 0xFFF19D20);
        box(9, 11, 14, 19, 3, 0xFFFFC633);
        line(12, 17, 12, 28, 2, 0xFFFFF2A3);
        line(20, 17, 20, 28, 2, 0xFFED961E);
        for (final x in [9.0, 16.0, 23.0]) {
          oval(x, x == 16 ? 7 : 10, 12, 12, 0xFFFFFBE9);
        }
        box(6, 10, 5, 10, 2, 0xFFFFFBE9);
      case 'clap':
        void hand(int skin, int light) {
          for (var i = 0; i < 4; i++) {
            final x = 1.0 + i * 4.6;
            final y = [8.0, 4.0, 6.0, 10.0][i];
            box(x, y, 4.4, 23 - y, 2.2, skin);
            line(x + 1.6, y + 2, x + 1.6, y + 6, 1.2, light);
          }
          box(1, 17, 18.3, 16, 6, skin);
          line(15, 28, 23, 18, 5, skin);
          line(3, 20, 3, 25, 1.4, light);
        }
        c.save();
        c.translate(6, 14);
        c.rotate(-.54);
        hand(0xFFF79936, 0xFFFFD279);
        c.restore();
        c.save();
        c.translate(-2, 12);
        c.rotate(-.34);
        hand(0xFFFFCC55, 0xFFFFEE9D);
        c.restore();
        line(24, 7, 26, 2, 2, 0xFFFFDB74);
        line(29, 10, 34, 6, 2, 0xFFFFEAAC);
        line(32, 14, 37, 13, 2, 0xFFFFDB74);
      default:
        oval(20, 20, 22, 22, 0xFFFFD983);
    }
    c.restore();
  }
}
