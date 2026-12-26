import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/audio/sfx.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/screens/lobby_screen.dart';
import 'package:pok_client/storage/local_prefs.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  // Hold the font-cache lookup so Google Fonts never issues an HTTP request.
  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

// Exercise the real createRoom/joinRoom serialization without opening a socket.
class _Client extends PokClient {
  final requests = <JsonMap>[];
  final manualAttempts = <bool>[];
  Completer<void>? handshake;
  int connections = 0;

  @override
  bool get connecting => handshake != null;

  @override
  Future<void> manualReconnect() async {
    manualAttempts.add(connected);
    handshake = Completer<void>();
    notifyListeners();
    await handshake!.future;
    handshake = null;
    connected = true;
    notifyListeners();
  }

  @override
  Future<void> connect([String? host]) async {
    connections++;
    connected = true;
    notifyListeners();
  }

  @override
  void send(JsonMap msg) => requests.add(msg);

  @override
  void listRooms() {
    roomList = [
      RoomListItem.fromJson({
        'roomCode': 'PK2356',
        'phase': 'flop',
        'hostName': '房主名字特别长的牌桌',
        'allowPreflopRaise': true,
        'playerCount': 3,
        'onlineCount': 4,
      }),
    ];
    notifyListeners();
  }

  @override
  Future<void> waitForRoom() async {}
}

void main() {
  // Update checks are covered separately. The iOS variant skips Android HTTP.
  final platform = TargetPlatformVariant.only(TargetPlatform.iOS);
  late _Client client;
  final paths = PathProviderPlatform.instance;
  final audioEnabled = Sfx.instance.enabled;

  setUpAll(() async {
    PathProviderPlatform.instance = _Paths();
    // The load Future is cached and must outlive each test's fake clock.
    await LocalPrefs.instance.load();
    Sfx.instance.enabled = false;
  });

  tearDownAll(() {
    Sfx.instance.enabled = audioEnabled;
    PathProviderPlatform.instance = paths;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    client = _Client();
    addTearDown(client.dispose);
    LocalPrefs.instance.nickname = '';
    LocalPrefs.instance.lastRoomCode = '';
    await tester.pumpWidget(MaterialApp(home: LobbyScreen(client: client)));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final item = find.text(text);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String label, String text) async {
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  testWidgets('320 宽大厅可在入桌前手动连接，已在线可主动重连', (tester) async {
    await open(tester);
    for (final label in ['连接服务器', '重新连接']) {
      await tester.tap(find.text(label));
      await tester.pump();
      expect(find.text('连接中…'), findsOneWidget);
      await tester.tap(find.text('连接中…'));
      client.handshake!.complete();
      await tester.pumpAndSettle();
      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('重新连接'), findsOneWidget);
    }
    expect(client.manualAttempts, [false, true]);
    expect(client.requests, isEmpty);
  }, variant: platform);

  testWidgets('创建桌三组预设发送对应筹码、盲注和累计上限', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '  小明  ');
    for (final preset in [
      ('经典', 1000, 200),
      ('快节奏', 500, 100),
      ('深筹码', 2000, 400)
    ]) {
      await tap(tester, preset.$1);
      await tap(tester, '创建房间');
      expect(client.requests.last, {
        'type': 'create_room',
        'name': '小明',
        'avatarId': client.avatarId,
        'startingChips': preset.$2,
        'bigBlind': 10,
        'maxRaise': preset.$3,
      });
    }
    expect(client.connections, 1);
    expect(client.requests, hasLength(3));
  }, variant: platform);

  testWidgets('全员翻前加注与筹码预设独立，切回仅大盲兼容旧服', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '阿杰');
    await tap(tester, '全员可加');
    await tap(tester, '快节奏');
    await tap(tester, '创建房间');
    expect(client.requests.single['allowPreflopRaise'], true);
    expect(client.requests.single['startingChips'], 500);
    await tap(tester, '仅大盲');
    await tap(tester, '创建房间');
    expect(client.requests.last.containsKey('allowPreflopRaise'), false);
    expect(RoomSettings.fromJson(null).allowPreflopRaise, false);
    expect(RoomSettings.fromJson({'allowPreflopRaise': true}).allowPreflopRaise,
        true);
    expect(RoomListItem.fromJson({}).allowPreflopRaise, false);
    expect(tester.takeException(), isNull);
  }, variant: platform);

  testWidgets('赛制独立于筹码预设，按上限预览升盲，默认自由局', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '阿杰');
    await tap(tester, '20 手升盲');
    await tap(tester, '快节奏');
    expect(find.textContaining('10 → 20 → 30 → 40'), findsOneWidget);
    await tap(tester, '自定义');
    await fill(tester, '每轮累计加注上限', '25');
    expect(find.textContaining('10 → 20 → 25 → 25'), findsOneWidget);
    await tap(tester, '创建房间');
    expect(client.requests.last['roundHands'], 20);
    await tap(tester, '10 手定局');
    await tap(tester, '创建房间');
    expect(client.requests.last['roundHands'], 10);
    await tap(tester, '自由局');
    await tap(tester, '创建房间');
    expect(client.requests.last.containsKey('roundHands'), false);
    final settings = RoomSettings.fromJson({
      'roundHand': 5,
      'roundHands': 20,
      'bigBlind': 10,
      'nextBigBlind': 20,
    });
    expect(settings.matchLabel, '升盲 5/20 手');
    expect(settings.blindChange, '下手盲注 10/20');
    expect(tester.takeException(), isNull);
  }, variant: platform);

  testWidgets('自定义设置可在小屏展开，非法上限不发请求，修正后可创建', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '小红');
    await tap(tester, '自定义');
    await fill(tester, '起始筹码', '3600');
    await fill(tester, '大盲注', '25');
    await fill(tester, '每轮累计加注上限', '24');
    await tap(tester, '创建房间');
    expect(find.textContaining('上限应为 25'), findsOneWidget);
    expect(client.connections, 0);
    expect(client.requests, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await fill(tester, '每轮累计加注上限', '500');
    expect(find.textContaining('盲注 12/25'), findsOneWidget);
    await tap(tester, '收起设置');
    await tap(tester, '创建房间');
    expect(client.requests.single, {
      'type': 'create_room',
      'name': '小红',
      'avatarId': client.avatarId,
      'startingChips': 3600,
      'bigBlind': 25,
      'maxRaise': 500,
    });
    expect(tester.takeException(), isNull);
  }, variant: platform);

  testWidgets('房号校验后区分观战和普通入桌，房间号统一大写', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '小明');
    await fill(tester, '房间号', 'ab2');
    await tap(tester, '观战');
    expect(find.text('请输入 6 位房间号'), findsOneWidget);
    expect(client.requests, isEmpty);
    await fill(tester, '房间号', 'ab-23cd');
    await tap(tester, '观战');
    expect(client.requests.single, {
      'type': 'join_room',
      'roomCode': 'AB23CD',
      'name': '小明',
      'avatarId': client.avatarId,
      'spectate': true,
    });
    await tap(tester, '加入房间');
    expect(client.requests.last.containsKey('spectate'), isFalse);
    expect(client.requests.last['roomCode'], 'AB23CD');
    expect(client.requests, hasLength(2));
  }, variant: platform);

  testWidgets('在线列表选择观战也发送明确观战请求', (tester) async {
    await open(tester);
    await fill(tester, '你的昵称', '小明');
    await tap(tester, '在线房间');
    expect(find.textContaining('翻前全员可加'), findsOneWidget);
    final tile = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('观战'),
    );
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(client.requests.single['roomCode'], 'PK2356');
    expect(client.requests.single['spectate'], isTrue);
  }, variant: platform);
}
