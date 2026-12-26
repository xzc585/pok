import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/widgets/hand_history_sheet.dart';
import 'package:pok_client/widgets/playing_card.dart';

const _board = [
  CardModel(rank: 'T', suit: 'h'),
  CardModel(rank: 'J', suit: 'h'),
  CardModel(rank: 'Q', suit: 'h'),
  CardModel(rank: '8', suit: 's'),
  CardModel(rank: '5', suit: 's'),
];
const _hole = [
  CardModel(rank: 'K', suit: 'h'),
  CardModel(rank: 'A', suit: 'h')
];
const _other = [
  CardModel(rank: '3', suit: 'c'),
  CardModel(rank: '4', suit: 'd')
];
const _result = HandResult(
  roomCode: 'PK2356',
  pot: 120,
  communityCards: _board,
  winners: [
    HandWinner(
        seat: 1, name: '小明', amount: 80, handRank: '皇家同花顺', holeCards: _hole),
    HandWinner(
        seat: 1, name: '小明', amount: 40, handRank: '皇家同花顺', holeCards: _hole),
  ],
);

RoomState _room(
  int number, {
  String code = 'PK2356',
  String phase = 'hand_over',
  bool myTurn = false,
  bool spectating = false,
  bool showCards = true,
  int bet = 0,
  String? action,
}) =>
    RoomState.fromJson({
      'roomCode': code,
      'hostId': 'p1',
      'handNumber': number,
      'phase': phase,
      'yourSeat': 1,
      'isSpectator': spectating,
      'currentSeat': myTurn ? 1 : null,
      if (myTurn) 'legalActions': {'call': true, 'callAmount': 15},
      'communityCards': [
        for (final c in _board) {'rank': c.rank, 'suit': c.suit}
      ],
      'seats': [
        {
          'seat': 1,
          'id': 'p1',
          'name': '小明',
          'bet': bet,
          'lastAction': action,
          if (showCards)
            'holeCards': [
              for (final c in _hole) {'rank': c.rank, 'suit': c.suit}
            ],
        },
        {
          'seat': 2,
          'id': 'p2',
          'name': '另一个人',
          'holeCards': [
            for (final c in _other) {'rank': c.rank, 'suit': c.suit}
          ],
        },
      ],
    });

void main() {
  late HandHistory history;
  setUp(() => history = HandHistory());
  tearDown(() => history.dispose());

  test('按结算逐笔保留多池分配，忽略重复、未结算、错桌和错牌面的结果', () {
    history.observe(_room(1, phase: 'river'), _result, online: true);
    history.observe(_room(1, code: 'BAD222'), _result, online: true);
    history.observe(
        _room(1),
        const HandResult(
          roomCode: 'PK2356',
          pot: 120,
          communityCards: [],
          winners: [],
        ),
        online: true);
    expect(history.entries, isEmpty);
    history.observe(_room(1), _result, online: true);
    history.observe(_room(1), null, online: false);
    history.observe(_room(1), _result, online: true);
    final record = history.entries.single;
    expect(record.number, 1);
    expect(record.received, 120);
    expect(record.payouts.map((p) => p.amount), [80, 40]);
    expect(record.strength?.label, '皇家同花顺');
  });

  test('保留最近 20 手，同桌新局手号归零仍可记录，离桌清空', () {
    for (var n = 1; n <= 21; n++) {
      history.observe(_room(n), _result, online: true);
    }
    expect(history.entries, hasLength(20));
    expect(history.entries.first.number, 21);
    expect(history.entries.last.number, 2);
    history.observe(_room(0, phase: 'waiting'), null, online: true);
    history.observe(_room(1), _result, online: true);
    expect(history.entries.first.number, 1);
    expect(history.entries.first.session, 2);
    expect(history.entries[1].number, 21);
    history.observe(null, null, online: false);
    expect(history.entries, isEmpty);
  });

  test('断线期间重开新局，重连后遇到同手号的在打牌局仍会记录', () {
    history.observe(_room(1), _result, online: true);
    history.observe(_room(1), null, online: false);
    history.observe(_room(1, phase: 'river'), null, online: true);
    history.observe(_room(1), _result, online: true);
    expect(history.entries.map((e) => e.session), [2, 1]);
  });

  test('只收录服务端确认的本人行动，断线后不推断下注', () {
    final before = _room(3, phase: 'river', myTurn: true, bet: 5);
    final after = _room(3, phase: 'river', bet: 20, action: 'call');
    history.observe(before, null, online: true);
    history.observe(before, null, online: true);
    history.observe(after, null, online: true);
    history.observe(after, null, online: true);
    history.observe(before, null, online: true);
    history.observe(before, null, online: false);
    history.observe(after, null, online: true);
    history.observe(_room(3), _result, online: true);
    expect(history.entries.single.actions, ['河牌 · 跟注 15']);
  });

  test('观战或未收到本人底牌时不从赢家字段补牌', () {
    history.observe(_room(1, spectating: true), _result, online: true);
    expect(history.entries.single.hole, isEmpty);
    expect(history.entries.single.received, 0);
    history.observe(_room(2, showCards: false), _result, online: true);
    expect(history.entries.first.hole, isEmpty);
    expect(history.entries.first.strength, isNull);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () => showHandHistorySheet(context, history),
                  child: const Text('回顾'),
                )),
      ),
    ));
    await tester.tap(find.text('回顾'));
    await tester.pumpAndSettle();
  }

  testWidgets('320 宽显示公开牌、本人手牌和分配，回到本人行动时自动收起', (tester) async {
    await open(tester);
    expect(find.text('还没有结算记录'), findsOneWidget);
    history.observe(_room(1), _result, online: true);
    await tester.pumpAndSettle();
    expect(find.text('第 1 手'), findsOneWidget);
    expect(find.text('底池 120'), findsOneWidget);
    expect(find.text('分得 80'), findsOneWidget);
    expect(find.text('分得 40'), findsOneWidget);
    expect(find.byType(PlayingCardWidget), findsNWidgets(7));
    expect(tester.takeException(), isNull);
    history.observe(_room(2, phase: 'river', myTurn: true), null, online: true);
    await tester.pumpAndSettle();
    expect(find.text('牌局回顾'), findsNothing);
    expect(find.text('回顾'), findsOneWidget);
  });

  testWidgets('观战回顾仅显示公共牌，旧牌局可展开且不会误关牌桌', (tester) async {
    for (final number in [1, 2]) {
      history.observe(_room(number, spectating: true), _result, online: true);
    }
    await open(tester);
    expect(find.byType(PlayingCardWidget), findsNWidgets(5));
    expect(find.text('我的底牌'), findsNothing);
    await tester.tap(find.text('第 2 手'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 手'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingCardWidget), findsNWidgets(5));
    await tester.tap(find.byTooltip('关闭回顾'));
    await tester.pumpAndSettle();
    expect(find.text('回顾'), findsOneWidget);
  });
}
