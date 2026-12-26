import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/audio/sfx.dart';
import 'package:pok_client/audio/voice.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/screens/lobby_screen.dart';
import 'package:pok_client/screens/table_screen.dart';
import 'package:pok_client/widgets/action_bar.dart';
import 'package:pok_client/widgets/countdown_ring.dart';
import 'package:pok_client/widgets/player_avatar.dart';
import 'package:pok_client/widgets/playing_card.dart';
import 'package:pok_client/widgets/table_felt.dart';

class _TestPaths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  // Keep Google Fonts on its fallback without fetching assets over HTTP.
  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

const _hero = 4;
String _nickname(int i) => '这是自定义的长昵称玩家$i';

RoomState _game({int current = _hero, bool folded = false, int? deadline}) =>
    RoomState.fromJson({
      'roomCode': 'PK2356',
      'hostId': 'p0',
      'phase': 'river',
      'handNumber': 7,
      'pot': 420,
      'yourSeat': _hero,
      'currentSeat': current,
      'actionDeadline':
          deadline ?? DateTime.now().millisecondsSinceEpoch + 30000,
      'communityCards': [
        for (final rank in ['T', 'J', 'Q']) {'rank': rank, 'suit': 'h'},
        {'rank': '3', 'suit': 'd'},
        {'rank': '8', 'suit': 'c'},
      ],
      'seats': [
        for (int i = 0; i < 6; i++)
          {
            'seat': i,
            'id': 'p$i',
            'avatarId': i,
            'name': _nickname(i),
            'chips': 120000 - i * 10,
            'bet': i == _hero ? 5 : 20,
            'isDealer': i == 0,
            'isSmallBlind': i == 1,
            'isBigBlind': i == 2,
            'folded': i == _hero && folded,
            if (i == _hero)
              'holeCards': [
                {'rank': 'K', 'suit': 'h'},
                {'rank': 'A', 'suit': 'h'},
              ],
          },
      ],
      if (current == _hero)
        'legalActions': {
          'fold': true,
          'call': true,
          'callAmount': 15,
          'raise': true,
          'minRaise': 35,
          'maxRaise': 200,
          'allIn': true,
        },
    });

class _TableClient extends PokClient {
  _TableClient() {
    connected = true;
    playerId = 'p$_hero';
    room = _game();
  }

  final sent = <JsonMap>[];
  int reconnects = 0;
  Completer<void>? restoring;

  @override
  bool get connecting => restoring != null;

  @override
  bool get roomReady => connected && !connecting && room != null;

  @override
  void send(JsonMap msg) => sent.add(msg);

  void update(RoomState next) {
    room = next;
    notifyListeners();
  }

  void loseConnection() {
    connected = false;
    notifyListeners();
  }

  void rejectAction() {
    lastError = '下注金额无效，请重新选择';
    notifyListeners();
  }

  @override
  Future<void> manualReconnect() async {
    reconnects++;
    // The transport is up, but the authoritative room state is still pending.
    connected = true;
    restoring = Completer<void>();
    notifyListeners();
    await restoring!.future;
    restoring = null;
    update(_game());
  }
}

void main() {
  late _TableClient client;
  final paths = PathProviderPlatform.instance;

  setUpAll(() {
    PathProviderPlatform.instance = _TestPaths();
    Sfx.instance.enabled = false;
    Voice.instance.enabled = false;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = paths;
    Sfx.instance.enabled = true;
    Voice.instance.enabled = true;
  });

  Future<void> open(WidgetTester tester,
      {Size size = const Size(320, 568)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    client = _TableClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(home: TableScreen(client: client)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  for (final size in [const Size(320, 568), const Size(390, 844)]) {
    testWidgets('${size.width.toInt()} 宽六人牌桌显示长昵称、本人行动区和最佳五张', (tester) async {
      await open(tester, size: size);
      expect(find.byType(PlayerAvatar), findsNWidgets(6));
      expect(find.text('轮到你行动'), findsOneWidget);
      expect(find.text('跟注 15').hitTestable(), findsOneWidget);
      expect(find.textContaining('皇家同花顺'), findsOneWidget);
      expect(find.text('底池 420'), findsOneWidget);
      final cards =
          tester.widgetList<PlayingCardWidget>(find.byType(PlayingCardWidget));
      expect(cards.where((w) => w.highlighted).map((w) => w.card!.rank),
          unorderedEquals(['T', 'J', 'Q', 'K', 'A']));
      final felt = tester.getRect(find.byType(TableFelt));
      final seats = <Rect>[];
      for (var i = 0; i < 6; i++) {
        final name = tester.widget<Text>(find.text(_nickname(i)));
        expect(name.overflow, TextOverflow.ellipsis);
        final seat = tester.getRect(find.descendant(
            of: find.byType(TableFelt), matching: find.byKey(ValueKey(i))));
        expect(felt.contains(seat.center), isTrue);
        expect(seats.any(seat.overlaps), isFalse);
        seats.add(seat);
      }
      expect(felt.overlaps(tester.getRect(find.byType(ActionBar))), isFalse);
      client.update(_game(current: 1, folded: true));
      await tester.pumpAndSettle();
      expect(find.text('等待 ${_nickname(1)} 行动'), findsOneWidget);
      expect(find.textContaining('我的牌型'), findsNothing);
      expect(find.byType(ActionBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('倒计时局部更新，不重建牌面和下注栏', (tester) async {
    await open(tester);
    final ring = tester.widget<CountdownRing>(find.byType(CountdownRing));
    final table = tester.widget<TableFelt>(find.byType(TableFelt));
    final actions = tester.widget<ActionBar>(find.byType(ActionBar));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.widget<CountdownRing>(find.byType(CountdownRing)),
        isNot(same(ring)));
    expect(tester.widget<TableFelt>(find.byType(TableFelt)), same(table));
    expect(tester.widget<ActionBar>(find.byType(ActionBar)), same(actions));
  });

  testWidgets('掉线保留牌面，手动重连等新状态到达才恢复出牌', (tester) async {
    await open(tester);
    client.loseConnection();
    await tester.pump();
    expect(find.text('牌桌连接中断'), findsOneWidget);
    expect(find.byType(ActionBar), findsNothing);
    expect(find.byType(TurnClock), findsNothing);
    expect(find.byType(PlayerAvatar), findsNWidgets(6));
    await tester.tap(find.text('重连').last);
    await tester.pump();
    expect(client.connected, isTrue);
    expect(find.text('正在同步牌局…'), findsOneWidget);
    expect(find.byType(ActionBar), findsNothing);
    await tester.tap(find.text('连接中…').last);
    expect(client.reconnects, 1);
    client.restoring!.complete();
    await tester.pumpAndSettle();
    expect(find.text('牌桌连接中断'), findsNothing);
    expect(find.byType(TurnClock), findsOneWidget);
    expect(find.text('跟注 15').hitTestable(), findsOneWidget);
    await tester.tap(find.text('跟注 15'));
    await tester.pump();
    expect(client.sent, [
      {'type': 'action', 'action': 'call'}
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点跟注时同一行动轮刚收到新快照，旧操作不发送且能立即重试', (tester) async {
    await open(tester);
    final refreshed = _game(deadline: client.room!.actionDeadline);
    // The new snapshot reached the client just before the next frame.
    client.update(refreshed);
    await tester.tap(find.text('跟注 15'));
    await tester.pump();
    expect(client.sent, isEmpty);
    expect(find.textContaining('等待同步'), findsNothing);
    expect(find.text('跟注 15').hitTestable(), findsOneWidget);
    await tester.tap(find.text('跟注 15'));
    await tester.pump();
    expect(client.sent.map((m) => m['action']), ['call']);
  });

  testWidgets('出手被拒后，错误提示不遮挡立即重试', (tester) async {
    await open(tester);
    await tester.tap(find.text('跟注 15'));
    await tester.pump();
    expect(find.textContaining('等待同步'), findsOneWidget);
    client.rejectAction();
    await tester.pumpAndSettle();
    expect(find.textContaining('下注金额无效'), findsOneWidget);
    expect(find.text('跟注 15').hitTestable(), findsOneWidget);
    await tester.tap(find.text('跟注 15'));
    await tester.pump();
    expect(client.sent.map((m) => m['action']), ['call', 'call']);
  });

  testWidgets('正常在线时主动重连先确认，取消不会中断行动', (tester) async {
    await open(tester);
    await tester.tap(find.text('重连'));
    await tester.pumpAndSettle();
    expect(find.text('重新连接牌桌？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(client.reconnects, 0);
    expect(find.text('跟注 15').hitTestable(), findsOneWidget);
  });

  testWidgets('系统返回键需要确认，取消留桌，确认只离开一次', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('离开牌桌？'), findsOneWidget);
    await tester.tap(find.text('留在牌桌'));
    await tester.pumpAndSettle();
    expect(client.sent, isEmpty);
    expect(find.byType(TableScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回大厅'));
    await tester.pumpAndSettle();
    expect(client.sent, [
      {'type': 'leave_room'}
    ]);
    expect(client.room, isNull);
    expect(find.byType(TableScreen), findsNothing);
    expect(find.byType(LobbyScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
