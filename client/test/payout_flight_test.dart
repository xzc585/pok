import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/widgets/payout_flight.dart';
import 'package:pok_client/widgets/table_felt.dart';

RoomState _table({int hand = 5, String phase = 'hand_over'}) =>
    RoomState.fromJson({
      'roomCode': 'PK2356',
      'hostId': 'p4',
      'handNumber': hand,
      'phase': phase,
      'yourSeat': 4,
      'communityCards': [
        {'rank': 'A', 'suit': 'h'}
      ],
      'seats': [
        for (final seat in [4, 1, 0, 2])
          {'seat': seat, 'id': 'p$seat', 'name': '玩家$seat', 'chips': 100},
      ],
    });

HandResult _result(
        {int? hand = 5, String code = 'PK2356', String rank = 'A'}) =>
    HandResult.fromJson({
      'roomCode': code,
      'handNumber': hand,
      'communityCards': [
        {'rank': rank, 'suit': 'h'}
      ],
      'pot': 195,
      'winners': [
        {'seat': 0, 'name': '玩家0', 'amount': 60, 'potIndex': 0},
        {'seat': 4, 'name': '玩家4', 'amount': 60, 'potIndex': 0},
        {'seat': 4, 'name': '玩家4', 'amount': 60, 'potIndex': 1},
        {'seat': 1, 'name': '换座前的玩家', 'amount': 5},
        {'seat': 2, 'name': '玩家2', 'amount': 0},
        {'seat': 3, 'name': '已离开', 'amount': 10},
      ].map((w) => {...w, 'handRank': '顺子'}).toList(),
    });

void main() {
  test('等待区合并同一人的多池派彩，明细保留原始分池', () {
    final result = _result();
    expect(result.payoutSummary, contains('玩家4 分得 120 · 顺子'));
    expect(result.payoutSummary, isNot(contains('玩家2')));
    expect(result.winners.where((w) => w.seat == 4), hasLength(2));
  });

  int? tapped;
  Future<void> show(WidgetTester tester, RoomState room, HandResult? result,
      {bool reduced = false, Size size = const Size(390, 550)}) {
    return tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: SizedBox.fromSize(
            size: size,
            child: TableFelt(
              room: room,
              result: result,
              hand: null,
              bubbles: const {},
              seatBuilder: (seat) => GestureDetector(
                key: ValueKey('tap-${seat.seat}'),
                onTap: () => tapped = seat.seat,
                child: const ColoredBox(
                  color: Colors.black,
                  child: SizedBox(width: 96, height: 90),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  final flight = find.byType(PayoutFlight);
  final chips = find.descendant(of: flight, matching: find.byType(CustomPaint));

  testWidgets('底池中心与实际座位对齐，主池平分和边池合并到同一玩家，点击穿透', (tester) async {
    await show(tester, _table(), null);
    await tester.pumpAndSettle();
    expect(chips, findsNothing);
    for (final size in [const Size(390, 550), const Size(320, 220)]) {
      await show(tester, _table(), _result(), size: size);
      await tester.pump(const Duration(milliseconds: 160));
      final payout = tester.widget<PayoutFlight>(flight);
      final corner = tester.getTopLeft(flight);
      final pot = tester.getCenter(find.byIcon(Icons.toll_rounded));
      expect((corner + payout.origin).dy, closeTo(pot.dy, .01));
      expect(payout.origin.dx, closeTo(size.width / 2, .01));
      expect(payout.payouts.keys, unorderedEquals([0, 4]));
      for (final seat in [0, 4]) {
        final center = tester.getCenter(find.byKey(ValueKey('tap-$seat')));
        final target = payout.payouts[seat]!;
        expect(
            (corner + target.bounds.center - center).distance, lessThan(.01));
        expect(target.amount, seat == 0 ? 60 : 120);
      }
      expect(chips, findsOneWidget);
    }
    await tester.pump(const Duration(milliseconds: 380));
    expect(find.text('分得 120'), findsOneWidget);
    expect(find.text('分得 60'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tap-4')));
    expect(tapped, 4);
    await tester.pumpAndSettle();
    expect(chips, findsNothing);
  });

  testWidgets('重复快照不重播，换手和离桌中止动画且无残留', (tester) async {
    await show(tester, _table(), _result());
    await tester.pump(const Duration(milliseconds: 720));
    await show(tester, _table(), _result());
    await tester.pump(const Duration(milliseconds: 400));
    expect(chips, findsNothing);
    await show(tester, _table(), _result());
    expect(chips, findsNothing);
    await show(tester, _table(hand: 6), _result(hand: 6));
    expect(chips, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await show(tester, _table(hand: 7, phase: 'flop'), _result(hand: 6));
    expect(flight, findsNothing);
    await show(tester, _table(hand: 7), _result(hand: 7));
    expect(chips, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('忽略错桌、错手和错牌面，旧服缺少手号仍支持。减少动画切换不补播', (tester) async {
    for (final bad in [
      _result(hand: 4),
      _result(code: 'OTHER'),
      _result(rank: 'Q')
    ]) {
      await show(tester, _table(), bad);
      expect(chips, findsNothing);
    }
    await show(tester, _table(), _result(hand: null));
    expect(chips, findsOneWidget);
    await show(tester, _table(), _result(), reduced: true);
    expect(chips, findsNothing);
    await show(tester, _table(), _result());
    expect(chips, findsNothing);
    await show(tester, _table(hand: 6), _result(hand: 6), reduced: true);
    await tester.pumpAndSettle();
    expect(chips, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
