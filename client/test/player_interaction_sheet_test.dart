import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/audio/sfx.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/widgets/player_avatar.dart';
import 'package:pok_client/widgets/player_interaction_sheet.dart';

const _name = '一位昵称很长的牌桌玩家';

RoomState _game({
  String id = 'target',
  String code = 'AB1234',
  int chips = 1270,
  int net = 270,
  bool spectator = false,
  bool online = true,
  bool bot = false,
}) =>
    RoomState.fromJson({
      'roomCode': code,
      'hostId': 'target',
      'phase': 'flop',
      'currentSeat': 2,
      'yourSeat': spectator ? null : 0,
      'isSpectator': spectator,
      'seats': [
        {'id': 'me', 'seat': 0, 'name': '自己'},
        {
          'id': id,
          'seat': 2,
          'name': _name,
          'chips': chips,
          'bet': 35,
          'connected': online,
          'isBot': bot,
        },
      ],
      'ranking': [
        {'seat': 2, 'name': _name, 'net': net, 'chips': chips},
      ],
    });

class _Client extends PokClient {
  _Client() {
    room = _game();
    playerId = 'me';
    connected = true;
  }

  final messages = <JsonMap>[];
  bool synced = true;

  @override
  bool get roomReady => connected && synced;

  @override
  void send(JsonMap msg) => messages.add(msg);

  void update(RoomState next) {
    room = next;
    notifyListeners();
  }
}

void main() {
  late _Client client;

  setUp(() {
    client = _Client();
    Sfx.instance.enabled = false;
  });

  tearDown(() {
    Sfx.instance.enabled = true;
    client.dispose();
  });

  Future<void> open(WidgetTester tester,
      {double height = 310, double scale = 1, bool self = false}) async {
    var visible = true;
    final target = self ? client.room!.seats.first : client.room!.seats.last;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            width: 320,
            height: height,
            child: StatefulBuilder(builder: (_, setState) {
              if (!visible) return const SizedBox.shrink();
              return PlayerInteractionSheet(
                key: ValueKey(target.id),
                client: client,
                target: target,
                onClose: () => setState(() => visible = false),
              );
            }),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> tap(WidgetTester tester, String name) async {
    final button = find.text(name);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('320 宽显示实时筹码和座位状态，点遮罩或关闭不发送', (tester) async {
    await open(tester);
    expect(find.byType(PlayerAvatar), findsOneWidget);
    expect(find.text(_name), findsOneWidget);
    expect(find.textContaining('3 号座 · 房主 · 行动中'), findsOneWidget);
    for (final title in [
      '喝彩',
      '逗趣',
      '剩余筹码',
      '本轮投入',
      '本桌净分',
      '1270',
      '35',
      '+270'
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    for (final prop in propOptions) {
      expect(find.text(prop.$2).hitTestable(), findsOneWidget);
    }
    client.update(_game(chips: 875, net: -125));
    await tester.pump();
    expect(find.text('875'), findsOneWidget);
    expect(find.text('-125'), findsOneWidget);
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerInteractionSheet), findsNothing);
    await open(tester);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerInteractionSheet), findsNothing);
    expect(client.messages, isEmpty);
  });

  testWidgets('六种道具按服务器协议逐个发送，点选后自动关闭', (tester) async {
    client.update(_game(bot: true));
    for (final prop in propOptions) {
      await open(tester);
      expect(find.textContaining('机器人'), findsOneWidget);
      await tap(tester, prop.$2);
      expect(find.byType(PlayerInteractionSheet), findsNothing);
      expect(client.messages.last, {
        'type': 'throw_prop',
        'toSeat': 2,
        'prop': prop.$1,
      });
    }
    expect(client.messages, hasLength(6));
  });

  testWidgets('最近与常用按实际选择记录，两个入口分别发送对应道具', (tester) async {
    for (final label in ['鲜花', '鲜花', '番茄', '最近', '常用']) {
      await open(tester);
      await tap(tester, label);
    }
    expect(client.messages.map((m) => m['prop']),
        ['flower', 'flower', 'tomato', 'tomato', 'flower']);
  });

  testWidgets('切换喊话只预览，点短句才向全桌发送带目标昵称的消息', (tester) async {
    await open(tester);
    await tap(tester, '喊话');
    expect(find.text('全桌可见'), findsOneWidget);
    expect(find.text('@$_name'), findsOneWidget);
    await tap(tester, '道具');
    await tap(tester, '喊话');
    expect(client.messages, isEmpty);
    await tap(tester, '打得漂亮');
    expect(client.messages.single['type'], 'chat');
    expect(client.messages.single['text'], '@$_name 打得漂亮');
    expect(find.byType(PlayerInteractionSheet), findsNothing);
  });

  testWidgets('按下到松开之间换人、断线或换桌，不把消息发给新目标', (tester) async {
    for (final next in [
      _game(id: 'replacement'),
      _game(online: false),
      _game(code: 'OTHER1'),
    ]) {
      client.update(_game());
      await open(tester);
      await tap(tester, '喊话');
      final gesture =
          await tester.startGesture(tester.getCenter(find.text('好牌')));
      client.update(next);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(client.messages, isEmpty);
    }
  });

  testWidgets('本人、观战者、离线与未恢复牌局不提供发送入口', (tester) async {
    await open(tester, self: true);
    expect(find.text('道具'), findsNothing);
    for (final state in [
      _game(spectator: true),
      _game(online: false),
      _game()
    ]) {
      client.update(state);
      client.synced = state.isSpectator || !state.seats.last.connected;
      await open(tester);
      expect(find.text('喊话'), findsNothing);
      expect(find.text('鲜花'), findsNothing);
    }
    expect(client.messages, isEmpty);
  });

  testWidgets('窄矮牌面大字号可滚动操作，单次点选只发送一条', (tester) async {
    await open(tester, height: 184, scale: 2);
    await tap(tester, '板砖');
    expect(client.messages.single['prop'], 'brick');
  });
}
