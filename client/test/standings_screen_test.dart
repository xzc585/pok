import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/audio/sfx.dart';
import 'package:pok_client/audio/voice.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/screens/table_screen.dart';
import 'package:pok_client/widgets/action_bar.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

RoomState _room({
  bool myTurn = false,
  bool canRaise = false,
  bool spectating = false,
  bool ended = false,
  String? choice,
}) {
  final players = [
    ('小明', 0, ended ? 1300 : 1200, ended ? 500 : 400),
    ('小红', 1, 0, -1000),
    ('大亨', 2, 1500, 500),
  ];
  return RoomState.fromJson({
    'roomCode': 'PK2356',
    'hostId': 'p0',
    'phase': ended ? 'hand_over' : 'river',
    'handNumber': 6,
    'pot': ended ? 0 : 100,
    'yourSeat': spectating ? null : 0,
    'isSpectator': spectating,
    'currentSeat': ended
        ? null
        : myTurn
            ? 0
            : 2,
    if (myTurn)
      'legalActions': {
        'fold': true,
        'check': true,
        if (canRaise) ...{
          'raise': true,
          'minRaise': 20,
          'maxRaise': 200,
          'allIn': true,
        },
      },
    'seats': [
      for (final player in players)
        {
          'seat': player.$2,
          'id': 'p${player.$2}',
          'name': player.$1,
          'avatarId': player.$2,
          'chips': player.$3,
          'isBot': player.$2 == 2,
          if (player.$2 == 0 && !spectating)
            'holeCards': [
              {'rank': 'A', 'suit': 'h'},
              {'rank': 'K', 'suit': 'h'},
            ],
        },
    ],
    'ranking': [
      for (final player in players)
        {
          'seat': player.$2,
          'name': player.$1,
          'avatarId': player.$2,
          'chips': player.$3,
          'net': player.$4,
          'totalBuyIn': player.$2 == 0 ? 1500 : 1000,
          'rebuyCount': player.$2 == 0 ? 1 : 0,
          'isBot': player.$2 == 2,
          'seated': true,
          'connected': true,
        },
    ],
    'sessionEnded': ended,
    if (ended) ...{
      'sessionEndedBy': '小红',
      'yourSessionChoice': spectating ? null : choice,
      'sessionVotes': [
        {'seat': 0, 'name': '小明', 'choice': choice},
        {'seat': 1, 'name': '小红', 'choice': null},
      ],
    },
  });
}

class _Client extends PokClient {
  _Client(RoomState initial) {
    connected = true;
    room = initial;
    playerId = initial.isSpectator ? 'viewer' : 'p0';
  }

  final sent = <JsonMap>[];

  @override
  bool get roomReady => connected && room != null;

  @override
  void send(JsonMap msg) => sent.add(msg);

  void update(RoomState next, {bool online = true}) {
    room = next;
    connected = online;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final paths = PathProviderPlatform.instance;
  final sounds = Sfx.instance.enabled;
  final speech = Voice.instance.enabled;
  late _Client client;
  String? copied;

  setUpAll(() {
    PathProviderPlatform.instance = _Paths();
    Sfx.instance.enabled = false;
    Voice.instance.enabled = false;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = paths;
    Sfx.instance.enabled = sounds;
    Voice.instance.enabled = speech;
  });

  Future<void> open(WidgetTester tester, {RoomState? room}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    client = _Client(room ?? _room());
    addTearDown(client.dispose);
    copied = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.pumpWidget(MaterialApp(home: TableScreen(client: client)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  final standings = find.byTooltip('积分榜');
  final title = find.text('本桌积分榜');
  final ended = find.text('本局结束');
  Finder row(String name) => find.byKey(ValueKey('standing-$name'));

  testWidgets('320 宽积分榜能查看明细和计分说明，筛选后复制真人总榜名次', (tester) async {
    await open(tester);
    await tap(tester, standings);
    expect(title, findsOneWidget);
    expect(row('大亨'), findsOneWidget);
    await tap(tester, find.text('真人 2'));
    expect(row('大亨'), findsNothing);
    Finder detail(String label) =>
        find.descendant(of: row('小明'), matching: find.text(label));
    await tap(tester, detail('小明'));
    for (final label in ['累计带入', '1500', '已带走', '700', '本局补筹', '1 次']) {
      expect(detail(label), findsOneWidget);
    }
    await tap(tester, find.byTooltip('复制战绩'));
    expect(find.text('战绩已复制'), findsOneWidget);
    expect(copied, contains('第 2 名  小明  +400 分'));
    expect(copied, contains('尚未结算'));
    expect(copied, isNot(contains('大亨')));
    expect(copied, isNot(contains('PK2356')));
    await tap(tester, find.text('计分说明'));
    expect(find.textContaining('净分保留'), findsWidgets);
    await tap(tester, find.byTooltip('关闭积分榜'));
    expect(title, findsNothing);
    expect(client.sent, isEmpty);
  });

  testWidgets('切换到本人回合自动收榜，此时主动打开也能直接行动', (tester) async {
    await open(tester);
    await tap(tester, standings);
    client.update(_room(myTurn: true));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    await tap(tester, standings);
    expect(title, findsOneWidget);
    expect(find.byType(ActionBar), findsOneWidget);
    expect(find.text('过牌').hitTestable(), findsOneWidget);
    await tap(tester, find.text('过牌'));
    expect(client.sent, [
      {'type': 'action', 'action': 'check'},
    ]);
  });

  testWidgets('可加注时打开积分榜，快捷加注与出牌区仍可操作', (tester) async {
    await open(tester, room: _room(myTurn: true, canRaise: true));
    await tap(tester, standings);
    expect(title, findsOneWidget);
    expect(find.text('半池 50').hitTestable(), findsOneWidget);
    await tap(tester, find.text('半池 50'));
    expect(client.sent, isEmpty);
    await tap(tester, find.text('加注至 50'));
    expect(client.sent, [
      {'type': 'action', 'action': 'raise', 'amount': 50},
    ]);
  });

  testWidgets('本局结束时显示同一榜单，可表决和改选，结束表决后自动收起', (tester) async {
    await open(tester);
    client.update(_room(ended: true));
    await tester.pumpAndSettle();
    expect(ended, findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.byTooltip('关闭积分榜'));
    expect(ended, findsNothing);
    await tap(tester, find.text('打开积分榜表决'));
    expect(ended, findsOneWidget);
    await tap(tester, find.text('准备继续'));
    expect(find.text('提交中…'), findsOneWidget);
    await tap(tester, find.text('开新一局'));
    expect(client.sent, hasLength(1));
    client.update(_room(ended: true, choice: 'continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已选择 1/2'), findsOneWidget);
    await tap(tester, find.text('准备继续'));
    expect(client.sent, hasLength(1));
    await tap(tester, find.text('开新一局'));
    expect(client.sent, [
      {'type': 'session_choice', 'choice': 'continue'},
      {'type': 'session_choice', 'choice': 'new_game'},
    ]);
    client.update(_room());
    await tester.pumpAndSettle();
    expect(ended, findsNothing);
    expect(title, findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('观战收到表决时只能查看结果，不能代替在座玩家投票', (tester) async {
    await open(tester, room: _room(spectating: true));
    client.update(_room(ended: true, spectating: true));
    await tester.pumpAndSettle();
    expect(ended, findsOneWidget);
    expect(find.text('准备继续'), findsNothing);
    expect(find.text('开新一局'), findsNothing);
    expect(client.sent, isEmpty);
  });

  testWidgets('表决中断线不会投票，重连收到快照后恢复表决', (tester) async {
    await open(tester, room: _room(ended: true));
    expect(ended, findsOneWidget);
    client.update(_room(ended: true), online: false);
    await tester.pumpAndSettle();
    for (final label in ['准备继续', '开新一局']) {
      final target = find.text(label).hitTestable();
      if (target.evaluate().isNotEmpty) await tap(tester, target);
    }
    expect(client.sent, isEmpty);
    client.update(_room(ended: true));
    await tester.pumpAndSettle();
    expect(ended, findsOneWidget);
    await tap(tester, find.text('开新一局'));
    expect(
        client.sent.single, {'type': 'session_choice', 'choice': 'new_game'});
  });
}
