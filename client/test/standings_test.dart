import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/models/standings.dart';

Map<String, dynamic> _row(
  String name,
  int seat,
  int net, {
  int chips = 0,
  int buyIn = 1000,
  bool bot = false,
  bool online = true,
  int rebuys = 0,
}) =>
    {
      'name': name,
      'seat': seat,
      'chips': chips,
      'net': net,
      'totalBuyIn': buyIn,
      'connected': online,
      'isBot': bot,
      'seated': seat >= 0,
      'rebuyCount': rebuys,
    };

RoomState _room(
  List<Map<String, dynamic>> ranking, {
  String phase = 'hand_over',
  bool spectator = false,
}) =>
    RoomState.fromJson({
      'roomCode': 'PK2356',
      'hostId': 'private-id',
      'phase': phase,
      'isSpectator': spectator,
      'yourSeat': 0,
      'seats': [
        {
          'seat': 0,
          'name': '小明',
          'id': 'private-id',
          'chips': 1742,
          'holeCards': [
            {'rank': 'A', 'suit': 'h'},
            {'rank': 'K', 'suit': 'h'},
          ],
        },
        {'seat': 1, 'name': '小明', 'id': 'another', 'isBot': true},
      ],
      'ranking': ranking,
    });

void main() {
  test('净分降序，同分并列不按筹码拆名次，真人筛选保留总榜次序', () {
    final room = _room([
      _row('小明', 0, 0, chips: 1000),
      _row('B', 2, 50, chips: 900),
      _row('机器人一号', 1, 50, chips: 1050, bot: true),
      _row('A', 3, 50, chips: 900),
      _row('小红', 4, -150, chips: 850),
    ]);
    final table = Standings.fromRoom(room, playerId: 'private-id');
    expect(
        table.rows.map((r) => r.entry.name), ['机器人一号', 'A', 'B', '小明', '小红']);
    expect(table.rows.map((r) => r.rank), [1, 1, 1, 4, 5]);
    expect(table.rows.map((r) => r.tied), [true, true, true, false, false]);
    expect(table.players.map((r) => r.rank), [1, 1, 4, 5]);
    expect(table.me, same(table.players[2]));
    expect(
        table.rows.map((r) => r.netText), ['+50', '+50', '+50', '0', '-150']);
    expect(room.ranking.first.name, '小明');
    expect(() => table.rows.clear(), throwsUnsupportedError);
    expect(() => table.players.clear(), throwsUnsupportedError);
  });

  test('只标记本人当前座位，同名其他席、机器人、观战与旧连接不匹配', () {
    final entries = [
      _row('小明', 1, 100, bot: true),
      _row('小明', -1, 70),
      _row('小明', 0, 60),
      _row('小明', 3, 50),
    ];
    final room = _room(entries);
    final table = Standings.fromRoom(room, playerId: 'private-id');
    expect(table.rows.where((r) => r.mine).single.entry.seat, 0);
    expect(Standings.fromRoom(room).me, isNull);
    expect(Standings.fromRoom(room, playerId: 'another').me, isNull);
    expect(
        Standings.fromRoom(_room(entries, spectator: true),
                playerId: 'private-id')
            .me,
        isNull);
    for (final wrong in [
      _row('其他昵称', 0, 0),
      _row('小明', 0, 0, bot: true),
      _row('小明', 2, 0),
    ]) {
      expect(Standings.fromRoom(_room([wrong]), playerId: 'private-id').me,
          isNull);
    }
  });

  test('上座状态区分观战、断线、离席和移除的机器人', () {
    final board = Standings.fromRoom(_room([
      _row('真人', 0, 60),
      _row('机器人', 1, 50, bot: true),
      _row('断开', 2, 40, online: false),
      _row('围观', -1, 30),
      _row('已走', -1, 20, online: false),
      _row('离席机器人', -1, 10, online: false, bot: true),
    ]));
    expect(
        board.rows.map((r) => r.status), ['在座', '机器人', '断线', '观战', '离席', '离席']);
    expect(board.players.map((r) => r.entry.name), ['真人', '断开', '围观', '已走']);
  });

  test('净分包含历次带入和带走，补筹或重开本身不改变净分，异常金额不展示', () {
    final before = Standings.fromRoom(_room([
      _row('小明', 0, 80, chips: 1580, buyIn: 1500, rebuys: 1),
    ]));
    final after = Standings.fromRoom(_room([
      _row('小明', 0, 80, chips: 1000, buyIn: 2500),
      _row('异常', 2, 0, chips: 1200),
      _row('离席', -1, -50, online: false),
    ], phase: 'waiting'));
    expect(before.rows.single.cashOut, 0);
    expect(before.rows.single.entry.rebuyCount, 1);
    expect(after.rows.first.netText, '+80');
    expect(after.rows.first.entry.rebuyCount, 0);
    expect(after.rows.map((r) => r.cashOut), [1580, null, 950]);
    expect(after.unsettled, isFalse);
    expect(before.unsettled, isFalse);
    expect(Standings.rules, contains('净分保留'));
  });

  test('缺少历史记账时不把在座筹码当净分', () {
    for (final room in [
      _room([]),
      _room([_row('小明', 0, 0, chips: 1742)..remove('net')]),
      _room([_row('小明', 0, 0, chips: 1742)..remove('totalBuyIn')]),
      _room([_row('小明', 0, 1742, chips: 1742, buyIn: 0)]),
      _room([
        {'seat': 0, 'name': '小明', 'chips': 1742}
      ]),
    ]) {
      final board = Standings.fromRoom(room, playerId: 'private-id');
      expect(board.rows, isEmpty);
      expect(board.me, isNull);
      expect(board.shareText(), contains('暂无积分记录'));
      expect(board.shareText(), isNot(contains('1742')));
    }
  });

  test('分享说明本桌累计和未结算，不泄露房号、底牌、支付信息或用户标识', () {
    final board = Standings.fromRoom(
        _room([
          _row('大亨', 1, 500, bot: true),
          _row('小明', 0, 70),
          _row('pk2356', 2, -15),
          _row('收款码123456', 3, -30),
          _row('一行\n换行', 4, -40),
        ], phase: 'flop'),
        playerId: 'private-id');
    final text = board.shareText(playersOnly: true);
    expect(board.unsettled, isTrue);
    expect(text, contains('本桌累计净分'));
    expect(text, contains('尚未结算'));
    expect(text, contains('第 2 名  小明  +70 分'));
    expect(text, contains('一行 换行'));
    expect(board.shareText(), contains('大亨（机器人）'));
    for (final secret in [
      '大亨',
      'pk2356',
      '收款',
      '123456',
      'private-id',
      '♥',
      '1742'
    ]) {
      expect(text.toLowerCase(), isNot(contains(secret)));
    }
  });
}
