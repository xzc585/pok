import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/widgets/action_bar.dart';

RoomState _turn({
  String phase = 'flop',
  int bet = 5,
  int chips = 500,
  int call = 15,
  int pot = 85,
  int min = 30,
  int max = 200,
  bool raise = true,
  bool allIn = true,
  bool allowPreflopRaise = false,
  bool opponentAllIn = false,
  int? deadline = 100,
}) =>
    RoomState.fromJson({
      'roomCode': 'test',
      'hostId': 'me',
      'phase': phase,
      'settings': {'allowPreflopRaise': allowPreflopRaise},
      'yourSeat': 1,
      'currentSeat': 1,
      'seats': [
        {'seat': 1, 'id': 'me', 'name': 'Hero', 'bet': bet, 'chips': chips},
        if (opponentAllIn) ...[
          {
            'seat': 2,
            'id': '2',
            'name': '对家',
            'bet': bet + call,
            'allIn': true
          },
          {'seat': 3, 'id': '3', 'name': '弃牌', 'folded': true},
        ],
      ],
      'pot': pot,
      'actionDeadline': deadline,
      'legalActions': {
        'fold': true,
        'call': call > 0,
        'check': call == 0,
        'callAmount': call,
        'minRaise': min,
        'maxRaise': max,
        'raise': raise,
        'allIn': allIn,
      },
    });

void main() {
  final sent = <(String, int?)>[];
  setUp(sent.clear);

  Future<void> show(WidgetTester tester, RoomState room,
      {bool enabled = true, double scale = 1}) {
    return tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 300,
              child: ActionBar(
                room: room,
                enabled: enabled,
                onAction: (action, {amount}) => sent.add((action, amount)),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
  }

  testWidgets('翻牌前仅能跟弃与筹码不足是不同状态', (tester) async {
    await show(tester, _turn(phase: 'preflop', raise: false, allIn: false));
    expect(find.textContaining('仅大盲'), findsOneWidget);
    expect(find.textContaining('不足'), findsNothing);
    expect(find.text('本轮共 20'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(tester.getSize(find.byType(ActionBar)).height, 78);
    await tap(tester, '跟注 15');
    expect(sent, [('call', null)]);
  });

  testWidgets('翻前全员可加注的房间不会提示仅大盲，其他玩家全下会说明原因', (tester) async {
    await show(
        tester,
        _turn(
            phase: 'preflop',
            allowPreflopRaise: true,
            raise: false,
            allIn: false));
    expect(find.textContaining('仅大盲'), findsNothing);
    expect(find.text('本轮加注已封顶'), findsOneWidget);
    await show(
        tester,
        _turn(
            phase: 'preflop', opponentAllIn: true, raise: false, allIn: false));
    expect(find.text('其他玩家已全下，只能跟注或弃牌'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('半池满池先补跟，再按总注额发送，微调精确到 1', (tester) async {
    await show(tester, _turn());
    expect(tester.getSize(find.byType(ActionBar)).height, 144);
    await tap(tester, '满池 120');
    expect(find.text('再付 115'), findsOneWidget);
    expect(find.text('余 385'), findsOneWidget);
    await tap(tester, '最小 30');
    expect(find.text('再付 25'), findsOneWidget);
    await tap(tester, '半池 70');
    expect(find.text('加注至 70'), findsOneWidget);
    expect(find.text('再付 65'), findsOneWidget);
    expect(find.text('余 435'), findsOneWidget);
    await tester.tap(find.byTooltip('增加 1 筹码'));
    await tester.pump();
    expect(sent, isEmpty);
    await tap(tester, '加注至 71');
    expect(sent, [('raise', 71)]);
  });

  testWidgets('封顶加注显示实际付款和余额，可撤销且不会直接发出', (tester) async {
    await show(tester, _turn(pot: 900));
    expect(find.textContaining('半池'), findsNothing);
    expect(find.textContaining('满池'), findsNothing);
    await tap(tester, '最大 200');
    expect(find.text('余 305'), findsOneWidget);
    await tap(tester, '封顶至 200');
    expect(find.textContaining('再付 195  ·  剩余 305'), findsOneWidget);
    await tap(tester, '返回');
    expect(sent, isEmpty);
    await tap(tester, '封顶至 200');
    await tap(tester, '确认封顶');
    expect(sent, [('all_in', null)]);
  });

  testWidgets('筹码不够普通加注时保留短码全下', (tester) async {
    await show(tester, _turn(chips: 19, min: 24, max: 24, raise: false));
    expect(find.text('余 0'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    await tap(tester, '全下至 24');
    expect(sent, isEmpty);
    await tap(tester, '确认全下');
    expect(sent, [('all_in', null)]);
  });

  testWidgets('补筹改变剩余筹码后，即使目标相同也需重新确认', (tester) async {
    await show(tester, _turn(chips: 195));
    await tap(tester, '最大 200');
    await tap(tester, '全下至 200');
    expect(find.text('确认全下'), findsOneWidget);
    await show(tester, _turn(chips: 695));
    expect(find.text('确认全下'), findsNothing);
    await tap(tester, '封顶至 200');
    expect(find.textContaining('剩余 500'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('跟注用完全筹码及可过牌时弃牌均需确认', (tester) async {
    await show(tester, _turn(chips: 10, call: 10, raise: false, allIn: false));
    final call = tester.getRect(find.widgetWithText(FilledButton, '全下跟注 10'));
    await tap(tester, '全下跟注 10');
    final confirm = tester.getRect(find.widgetWithText(FilledButton, '确认跟注'));
    expect(confirm.overlaps(call), isFalse);
    expect(sent, isEmpty);
    await tap(tester, '确认跟注');
    expect(sent, [('call', null)]);
    await show(tester, _turn(phase: 'turn', call: 0));
    await tap(tester, '弃牌');
    expect(sent, hasLength(1));
    await tap(tester, '确认弃牌');
    expect(sent.last, ('fold', null));
  });

  testWidgets('加注额度不满大盲仅有唯一可选金额，也要求确认', (tester) async {
    await show(tester, _turn(min: 25, max: 25));
    expect(find.byType(Slider), findsNothing);
    await tap(tester, '封顶至 25');
    expect(sent, isEmpty);
    await tap(tester, '确认封顶');
    expect(sent, [('all_in', null)]);
  });

  testWidgets('连点、同轮重绘、补发计时不重复出手，回合改变解锁', (tester) async {
    await show(tester, _turn(deadline: null));
    await tester.tap(find.text('跟注 15'));
    await tester.tap(find.text('弃牌'));
    await show(tester, _turn());
    await show(tester, _turn());
    expect(find.textContaining('等待同步'), findsOneWidget);
    expect(sent, [('call', null)]);
    await show(tester, _turn(deadline: 200, call: 0));
    await tap(tester, '过牌');
    expect(sent.last, ('check', null));
    await show(tester, _turn(), enabled: false);
    expect(find.text('弃牌'), findsNothing);
  });

  testWidgets('窄屏大字与减少动画模式下高额筹码不溢出', (tester) async {
    await show(
        tester,
        _turn(
          chips: 1200000,
          bet: 1000,
          call: 2000,
          min: 10000,
          max: 100000,
          pot: 80000,
        ),
        scale: 2);
    await tap(tester, '最大 100000');
    await tap(tester, '封顶至 100000');
    expect(tester.takeException(), isNull);
  });
}
