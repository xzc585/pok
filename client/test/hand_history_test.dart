import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/models/hand_history.dart';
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

Map<String, dynamic> _move(
        String phase, int seat, String action, int paid, int to, int pot,
        [String source = 'player']) =>
    {
      'phase': phase,
      'seat': seat,
      'name': seat == 1 ? '小明' : '另一个人',
      'action': action,
      'paid': paid,
      'to': to,
      'pot': pot,
      'source': source,
      'holeCards': [
        {'rank': '3', 'suit': 'c'},
        {'rank': '4', 'suit': 'd'}
      ],
    };

HandResult _record(int number,
        {bool win = true, bool early = false, bool bad = false}) =>
    HandResult.fromJson({
      'roomCode': 'PK2356',
      'handNumber': number,
      'pot': early ? 15 : 120,
      'communityCards': [
        for (final c in _board) {'rank': c.rank, 'suit': c.suit}
      ],
      'winners': [
        {
          'seat': win ? 1 : 2,
          'name': win ? '小明' : '另一个人',
          'amount': early ? 15 : 120,
          'potIndex': 0,
          'handRank': early ? '对手弃牌' : '皇家同花顺',
        }
      ],
      'actions': [
        _move('preflop', 2, 'small_blind', 5, 5, 5, 'system'),
        _move('preflop', 1, 'big_blind', 10, 10, 15, 'system'),
        if (early)
          _move('preflop', 2, 'fold', 0, 5, 15, 'leave')
        else ...[
          _move('preflop', 2, 'call', 5, 10, 20),
          _move('preflop', 1, 'check', 0, 10, 20, 'timeout'),
          _move('flop', 1, 'cap', 80, 80, 100),
          _move('flop', 2, 'all_in', 50, 50, 150, 'bot'),
          _move('flop', 1, 'refund', 30, 50, 120, 'system'),
        ],
        if (bad) _move('flop', 2, 'unknown', 50, 50, 150),
      ],
    });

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

  test('按手号过滤迟到结果，复盘只保存公开动作与本人底牌，识别退款和自动发牌', () {
    history.observe(_room(2), _record(1), online: true, playerId: 'p1');
    expect(history.entries, isEmpty);
    history.observe(_room(2), _record(2), online: true, playerId: 'p1');
    final hand = history.entries.single;
    expect(hand.payouts.single.potIndex, 0);
    expect(hand.hole.map((c) => c.rank), ['K', 'A']);
    expect(
        hand.actions, ['翻前 · 大盲 10', '翻前 · 过牌', '翻牌 · 封顶至 80', '翻牌 · 退回 30']);
    expect(hand.steps.map((s) => s.event?.pot),
        [5, 15, 20, 20, 100, 150, 120, null, null]);
    expect(hand.steps.last.phase, HandStreet.river);
    history.observe(_room(3), _record(3), online: true, playerId: 'p2');
    expect(history.entries.first.hole, isEmpty);
    expect(history.entries.first.received, 0);
    expect(history.entries.first.actions, isEmpty);
    history.observe(_room(4), _record(4, bad: true), online: true);
    expect(history.entries.first.steps, isEmpty);
    expect(history.entries.first.received, 120);
  });

  test('多底池按手统计，观战、未拿到底牌、漏手和跨局不累加连胜', () {
    HandStats stats() => HandStats.fromNewest(history.entries);
    history.observe(_room(1, spectating: true), _result, online: true);
    history.observe(_room(2, showCards: false), _result, online: true);
    expect(stats().winRate, '—');
    history.observe(_room(3), _result, online: true);
    history.observe(_room(4), _record(4, early: true), online: true);
    history.observe(_room(5), _record(5, win: false), online: true);
    expect(stats().played, 3);
    expect(stats().wins, 2);
    expect(stats().winRate, '67%');
    expect(stats().streak, 2);
    expect(stats().biggestPayout, 120);
    history.observe(_room(6), _result, online: true);
    history.observe(_room(7), _result, online: true);
    history.observe(_room(9), _result, online: true);
    history.observe(_room(10, spectating: true), _result, online: true);
    history.observe(_room(11), _result, online: true);
    history.observe(_room(0, phase: 'waiting'), null, online: true);
    history.observe(_room(1), _result, online: true);
    history.observe(_room(2), _result, online: true);
    expect(stats().streak, 2);
    for (int n = 3; n <= 22; n++) {
      history.observe(_room(n), _record(n, win: false), online: true);
    }
    expect(stats().played, 20);
    expect(stats().wins, 0);
    expect(stats().streak, 0);
    expect(stats().biggestPayout, 0);
  });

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

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('小屏复盘按轮显示当时的公共牌，进退、退款和返回结算', (tester) async {
    history.observe(_room(1), _record(1), online: true);
    await open(tester);
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('主池'), findsOneWidget);
    await tester.tap(find.text('逐步复盘'));
    await tester.pumpAndSettle();
    expect(find.text('下一步').hitTestable(), findsOneWidget);
    expect(find.text('翻牌').hitTestable(), findsOneWidget);
    expect(find.byType(PlayingCardWidget), findsNWidgets(2));
    expect(find.text('小盲 5'), findsOneWidget);
    await tap(tester, '下一步');
    expect(find.text('大盲 10'), findsOneWidget);
    await tap(tester, '翻牌');
    expect(find.text('封顶至 80'), findsOneWidget);
    expect(find.byType(PlayingCardWidget), findsNWidgets(5));
    await tap(tester, '上一步');
    expect(find.textContaining('超时'), findsOneWidget);
    await tap(tester, '翻牌');
    await tap(tester, '下一步');
    await tap(tester, '下一步');
    expect(find.text('退回 30'), findsOneWidget);
    expect(find.text('底池 120'), findsOneWidget);
    await tap(tester, '转牌');
    expect(find.byType(PlayingCardWidget), findsNWidgets(6));
    await tap(tester, '河牌');
    expect(find.byType(PlayingCardWidget), findsNWidgets(7));
    await tap(tester, '回到结算');
    expect(find.text('分得 120'), findsOneWidget);
  });

  testWidgets('观战只回放公开行动，区分弃牌后补牌，轮到自己时退出复盘', (tester) async {
    history.observe(_room(1, spectating: true), _record(1, early: true),
        online: true);
    await open(tester);
    expect(find.text('胜率'), findsNothing);
    await tap(tester, '逐步复盘');
    expect(find.byType(PlayingCardWidget), findsNothing);
    await tap(tester, '转牌');
    expect(find.textContaining('弃牌结束'), findsOneWidget);
    expect(find.byType(PlayingCardWidget), findsNWidgets(4));
    history.observe(_room(2, phase: 'river', myTurn: true), null, online: true);
    await tester.pumpAndSettle();
    expect(find.text('牌局回顾'), findsNothing);
  });
}
