import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/widgets/prop_flight.dart';
import 'package:pok_client/widgets/prop_icon.dart';

class _Draws extends Fake implements Canvas {
  final colors = <Color>[];

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      colors.add(paint.color);
  @override
  void drawOval(Rect rect, Paint paint) => colors.add(paint.color);
  @override
  void drawRect(Rect rect, Paint paint) => colors.add(paint.color);
  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => colors.add(paint.color);
}

void main() {
  final completed = <String>[];
  var taps = 0;
  setUp(() {
    completed.clear();
    taps = 0;
  });

  Future<void> show(WidgetTester tester, String prop, {bool reduced = false}) {
    final event = PropEvent(
      prop: prop,
      fromName: '我',
      toName: '玩家',
      fromSeat: 5,
      toSeat: 1,
      ts: 1,
    );
    return tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
            child: SizedBox(
          width: 360,
          height: 450,
          child: Stack(fit: StackFit.expand, children: [
            GestureDetector(
                behavior: HitTestBehavior.opaque, onTap: () => taps++),
            PropFlightOverlay(
              event: event,
              from: seatAlignment(event.fromSeat, 5, 6),
              to: seatAlignment(event.toSeat, 5, 6),
              onDone: () => completed.add(prop),
            ),
          ]),
        )),
      ),
    ));
  }

  _Draws draw(WidgetTester tester) {
    final custom = tester.widget<CustomPaint>(find.byType(CustomPaint).first);
    final canvas = _Draws();
    custom.painter!.paint(canvas, const Size(360, 450));
    return canvas;
  }

  testWidgets('跨零号座位的飞行对准实际座位中心，弧顶抬升，点击可穿透', (tester) async {
    await show(tester, 'tomato');
    final origin = tester.getTopLeft(find.byType(PropFlightOverlay));
    Offset position() => tester.getCenter(find.byType(PropIcon)) - origin;
    expect(position().dx, closeTo(180, .01));
    expect(position().dy, closeTo(385.5, .01));
    await tester.pump(const Duration(milliseconds: 300));
    expect(position().dy, lessThan((385.5 + 96.34) / 2));
    expect(draw(tester).colors.length, greaterThan(2));
    await tester.tapAt(tester.getCenter(find.byType(PropIcon)));
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 300));
    expect(position().dx, closeTo(59.08, .01));
    expect(position().dy, closeTo(96.34, .01));
    expect(completed, isEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    expect(completed, ['tomato']);
    expect(draw(tester).colors, isEmpty);
  });

  testWidgets('六种道具分别着色，命中时只绘制轻量粒子和冲击圈', (tester) async {
    final colors = <Color>{};
    for (final prop in ['egg', 'tomato', 'flower', 'clap', 'beer', 'brick']) {
      await show(tester, prop);
      await tester.pump(const Duration(milliseconds: 710));
      final effects = draw(tester);
      expect(effects.colors.length, inInclusiveRange(5, 16));
      colors.add(effects.colors.first);
      await tester.pumpAndSettle();
    }
    expect(colors, hasLength(6));
    expect(completed, hasLength(6));
  });

  testWidgets('替换事件仅完成新动画，提前卸载不留回调或活动计时器', (tester) async {
    await show(tester, 'egg');
    await tester.pump(const Duration(milliseconds: 500));
    await show(tester, 'flower');
    await tester.pumpAndSettle();
    expect(completed, ['flower']);
    await show(tester, 'beer');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(completed, ['flower']);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('减少动画模式立即结束且只回调一次', (tester) async {
    await show(tester, 'brick', reduced: true);
    expect(find.byType(PropIcon), findsNothing);
    await tester.pumpAndSettle();
    expect(completed, ['brick']);
  });
}
