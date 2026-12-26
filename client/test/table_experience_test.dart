import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/audio/sfx.dart';
import 'package:pok_client/audio/voice.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/screens/table_screen.dart';
import 'package:pok_client/storage/local_prefs.dart';
import 'package:pok_client/widgets/action_bar.dart';
import 'package:pok_client/widgets/player_avatar.dart';
import 'package:pok_client/widgets/player_interaction_sheet.dart';
import 'package:pok_client/widgets/playing_card.dart';
import 'package:pok_client/widgets/rebuy_sheet.dart';
import 'package:pok_client/widgets/table_tools.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

RoomState _room({
  int initial = 1000,
  int credited = 0,
  bool spectator = false,
  bool myTurn = false,
  bool settled = false,
}) =>
    RoomState.fromJson({
      'roomCode': 'HX7890',
      'hostId': 'p0',
      'settings': {'startingChips': initial},
      'yourRebuyCount': credited == 0 ? 1 : 2,
      'handNumber': 9,
      'phase': settled ? 'hand_over' : 'river',
      'pot': 160,
      'isSpectator': spectator,
      'yourSeat': spectator ? null : 0,
      'currentSeat': settled
          ? null
          : myTurn
              ? 0
              : 1,
      'awaitingReady': settled,
      if (myTurn) 'legalActions': {'check': true, 'fold': true},
      'communityCards': [
        for (final suit in ['h', 's', 'c']) {'rank': 'Q', 'suit': suit},
        {'rank': '3', 'suit': 'h'},
        {'rank': '8', 'suit': 'd'},
      ],
      'seats': [
        {
          'seat': 0,
          'id': 'p0',
          'avatarId': 2,
          'name': '小明',
          'chips': 375 + credited,
          if (!spectator)
            'holeCards': [
              {'rank': 'A', 'suit': 'd'},
              {'rank': 'A', 'suit': 's'},
            ],
        },
        {'seat': 1, 'id': 'p1', 'avatarId': 7, 'name': '小红', 'chips': 1200},
      ],
    });

class _Client extends PokClient {
  _Client(RoomState initial) {
    connected = true;
    room = initial;
    playerId = initial.isSpectator ? 'watcher' : 'p0';
  }

  final messages = <JsonMap>[];

  @override
  bool get roomReady => connected && room != null;

  @override
  void send(JsonMap msg) => messages.add(msg);

  void update(RoomState next) {
    room = next;
    notifyListeners();
  }

  void settle() {
    update(_room(settled: true));
    lastHandResult = HandResult(
        roomCode: room!.roomCode,
        pot: 160,
        communityCards: room!.communityCards,
        winners: const [
          HandWinner(
              seat: 0, name: '小明', amount: 160, handRank: '葫芦', holeCards: []),
        ]);
    notifyListeners();
  }
}

void main() {
  final paths = PathProviderPlatform.instance;
  late _Client client;
  setUpAll(() {
    PathProviderPlatform.instance = _Paths();
    Sfx.instance.enabled = false;
    Voice.instance.enabled = false;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = paths;
    Sfx.instance.enabled = true;
    Voice.instance.enabled = true;
  });

  Future<void> open(WidgetTester tester, {RoomState? room}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    LocalPrefs.instance.saveTableOptions(
      showProps: true,
      showStrength: true,
      playVoiceChat: false,
      announceActions: false,
      tableSounds: false,
    );
    client = _Client(room ?? _room());
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(home: TableScreen(client: client)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> tap(WidgetTester tester, Finder control) async {
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  final avatar =
      find.byWidgetPredicate((w) => w is PlayerAvatar && w.avatarId == 7);
  final tools = find.byTooltip('牌桌工具');
  final rebuy = find.byTooltip(RegExp('补筹'));

  Future<void> enableReady(WidgetTester tester) async {
    await tap(tester, tools);
    await tap(tester, find.text('自动准备下一手'));
    await tap(tester, find.byTooltip('关闭'));
  }

  testWidgets('默认手动准备，开启后只为同一手发送一次准备', (tester) async {
    await open(tester);
    client.settle();
    await tester.pump(const Duration(seconds: 6));
    expect(client.messages, isEmpty);
    await enableReady(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(client.messages, isEmpty);
    client.update(_room(settled: true));
    await tester.pump(const Duration(seconds: 2));
    client.update(_room(settled: true));
    await tester.pump(const Duration(seconds: 5));
    expect(client.messages, [
      {'type': 'ready'}
    ]);
  });

  testWidgets('自动准备可撤销，断线重连不会代为准备', (tester) async {
    await open(tester);
    await enableReady(tester);
    client.settle();
    await tester.pumpAndSettle();
    await tap(tester, find.textContaining('自动准备 · 取消'));
    await tester.pump(const Duration(seconds: 5));
    await enableReady(tester);
    client.connected = false;
    client.update(_room(settled: true));
    await tester.pump();
    client.connected = true;
    client.update(_room(settled: true));
    await tester.pump(const Duration(seconds: 6));
    expect(client.messages, isEmpty);
  });

  testWidgets('点对方头像可送道具和公开喊话，各发一条对应命令', (tester) async {
    await open(tester);
    await tap(tester, avatar);
    expect(find.byType(PlayerInteractionSheet), findsOneWidget);
    expect(client.messages, isEmpty);
    await tap(tester, find.text('鲜花'));
    expect(client.messages.single,
        {'type': 'throw_prop', 'toSeat': 1, 'prop': 'flower'});
    expect(find.byType(PlayerInteractionSheet), findsNothing);
    await tap(tester, avatar);
    await tap(tester, find.text('喊话'));
    expect(find.text('全桌可见'), findsOneWidget);
    expect(client.messages, hasLength(1));
    await tap(tester, find.text('打得漂亮'));
    expect(client.messages, hasLength(2));
    expect(client.messages.last['type'], 'chat');
    expect(client.messages.last['text'], '@小红 打得漂亮');
    expect(find.byType(PlayerInteractionSheet), findsNothing);
  });

  testWidgets('轮到本人自动关闭头像互动，不误发消息，也不遮挡操作', (tester) async {
    await open(tester);
    await tap(tester, avatar);
    await tap(tester, find.text('喊话'));
    client.update(_room(myTurn: true));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerInteractionSheet), findsNothing);
    expect(find.byType(ActionBar), findsOneWidget);
    expect(find.text('过牌').hitTestable(), findsOneWidget);
    expect(client.messages, isEmpty);
  });

  testWidgets('牌桌工具打开回顾，可查看刚收到的结算和本人底牌', (tester) async {
    await open(tester);
    client.settle();
    await tester.pumpAndSettle();
    await tap(tester, tools);
    await tap(tester, find.text('牌局回顾'));
    expect(find.textContaining('我分得 160'), findsOneWidget);
    expect(find.text('我的底牌'), findsOneWidget);
    await tap(tester, find.byTooltip('关闭回顾'));
    expect(find.byType(TableScreen), findsOneWidget);
    expect(client.messages, isEmpty);
  });

  testWidgets('牌型提示开关同步控制牌力文字和桌面及底牌高亮', (tester) async {
    await open(tester);
    void expectStrength(bool visible) {
      expect(
          find.textContaining('葫芦'), visible ? findsOneWidget : findsNothing);
      final cards =
          tester.widgetList<PlayingCardWidget>(find.byType(PlayingCardWidget));
      expect(cards.where((c) => c.highlighted), hasLength(visible ? 5 : 0));
    }

    expectStrength(true);
    for (final visible in [false, true]) {
      await tap(tester, tools);
      await tap(tester, find.text('牌型提示和最佳五张'));
      expect(LocalPrefs.instance.showStrength, visible);
      await tap(
          tester,
          find.descendant(
              of: find.byType(TableTools), matching: find.byTooltip('关闭')));
      expectStrength(visible);
    }
    expect(client.messages, isEmpty);
  });

  for (final (initial, amount) in [(1000, 500), (999, 499)]) {
    testWidgets('初始 $initial 筹码，补筹 +$amount，确认连点只请求一次', (tester) async {
      await open(tester, room: _room(initial: initial));
      await tap(tester, rebuy);
      expect(find.byType(RebuySheet), findsOneWidget);
      expect(find.textContaining('本桌初始 $initial'), findsOneWidget);
      expect(find.textContaining('向下取整'),
          initial.isOdd ? findsOneWidget : findsNothing);
      expect(
          find.descendant(
              of: find.byType(RebuySheet),
              matching: find.text('${375 + amount}')),
          findsOneWidget);
      expect(client.messages, isEmpty);
      final confirm = find.text('确认补筹 +$amount');
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      expect(confirm.hitTestable(), findsOneWidget);
      final position = tester.getCenter(confirm);
      await tester.tap(confirm);
      // Repeat at the same screen location while the sheet is closing.
      await tester.tapAt(position);
      await tester.pumpAndSettle();
      expect(find.textContaining('补筹成功'), findsNothing);
      client.update(_room(initial: initial, credited: amount));
      await tester.pumpAndSettle();
      expect(find.text('补筹成功 +$amount · 当前 ${375 + amount}'), findsOneWidget);
      expect(client.messages, [
        {'type': 'broke_bonus'}
      ]);
      expect(find.byType(RebuySheet), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('打开补筹面板后变为观战，不能继续确认', (tester) async {
    await open(tester);
    await tap(tester, rebuy);
    client.update(_room(spectator: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接或座位已变化'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '确认补筹 +500');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(client.messages, isEmpty);
  });

  testWidgets('观战状态不能补筹或发起互动', (tester) async {
    await open(tester, room: _room(spectator: true));
    expect(find.textContaining('观战中'), findsWidgets);
    await tester.tap(rebuy);
    await tester.pumpAndSettle();
    expect(find.byType(RebuySheet), findsNothing);
    expect(tester.widget<PlayerAvatar>(avatar).onTap, isNull);
    expect(client.messages, isEmpty);
  });
}
