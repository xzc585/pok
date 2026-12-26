import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/net/ws_client.dart';
import 'package:pok_client/storage/local_prefs.dart';

void main() {
  late HttpServer server;
  late PokClient client;
  late String host;
  late StreamController<JsonMap> requests;
  late WebSocket socket;
  late int handshakes;
  late bool rejectNext;

  void reply(JsonMap data) => socket.add(jsonEncode(data));

  Future<void> requestJoin(String code) async {
    final incoming = requests.stream.first;
    client.joinRoom(code, '小明');
    final message = await incoming.timeout(const Duration(seconds: 2));
    expect(message['type'], 'join_room');
    expect(message['roomCode'], code);
  }

  Future<void> enter({bool spectating = false}) async {
    await client.connect(host);
    await requestJoin('ABCD');
    final done = client.waitForRoom();
    reply({'type': 'joined', 'playerId': 'p1'});
    reply({
      'type': 'room_state',
      'state': {
        'roomCode': 'ABCD',
        'hostId': 'p1',
        'phase': 'waiting',
        'isSpectator': spectating,
      },
    });
    await done;
    expect(client.room?.roomCode, 'ABCD');
    expect(client.playerId, 'p1');
  }

  setUp(() async {
    client = PokClient();
    LocalPrefs.instance.nickname = '小明';
    LocalPrefs.instance.lastRoomCode = 'OLD1';
    requests = StreamController<JsonMap>.broadcast();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host = '127.0.0.1:${server.port}';
    handshakes = 0;
    rejectNext = false;
    server.listen((request) async {
      handshakes++;
      if (rejectNext) {
        rejectNext = false;
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }
      socket = await WebSocketTransformer.upgrade(request);
      socket
          .listen((raw) => requests.add(jsonDecode(raw as String) as JsonMap));
    });
  });

  tearDown(() async {
    await client.disconnect();
    await server.close(force: true);
    await requests.close();
    client.dispose();
  });

  test('并发连接只握手一次，掉线且首次重试失败后继续回到原座位', () async {
    await Future.wait([client.connect(host), enter()]);
    expect(handshakes, 1);
    rejectNext = true;
    final restored =
        requests.stream.firstWhere((m) => m['type'] == 'reconnect');
    await socket.close();
    final message = await restored.timeout(const Duration(seconds: 8));
    expect(handshakes, 3);
    expect(message['roomCode'], 'ABCD');
    expect(message['name'], '小明');
    expect(message['force'], isFalse);
  });

  test('观战断线按原房号恢复观战，不占座', () async {
    await enter(spectating: true);
    await client.disconnect(keepSession: true, stopAutoReconnect: false);
    final restored = requests.stream.first;
    await client.tryAutoReconnect();
    final message = await restored.timeout(const Duration(seconds: 2));
    expect(message['type'], 'join_room');
    expect(message['roomCode'], 'ABCD');
    expect(message['spectate'], isTrue);
  });

  test('主动离开后重连只刷新大厅，保留预填房号', () async {
    await enter();
    final left = requests.stream.firstWhere((m) => m['type'] == 'leave_room');
    client.leaveRoom();
    await left.timeout(const Duration(seconds: 2));
    // 用后发的房间列表作为屏障，确认先发的过期状态已被处理。
    final listed = Completer<void>();
    final listing = requests.stream.first;
    client.listRooms();
    expect((await listing.timeout(const Duration(seconds: 2)))['type'],
        'list_rooms');
    void checkList() {
      if (!client.roomListLoading && !listed.isCompleted) listed.complete();
    }

    client.addListener(checkList);
    reply({'type': 'joined', 'playerId': 'stale'});
    reply({
      'type': 'room_state',
      'state': {'roomCode': 'ABCD', 'hostId': 'p1', 'phase': 'waiting'},
    });
    reply({'type': 'room_list', 'rooms': []});
    await listed.future.timeout(const Duration(seconds: 2));
    client.removeListener(checkList);
    expect(client.playerId, isNull);
    expect(client.room, isNull);
    await client.disconnect(keepSession: true, stopAutoReconnect: false);
    final next = requests.stream.first;
    await client.tryAutoReconnect();
    expect(
        (await next.timeout(const Duration(seconds: 2)))['type'], 'list_rooms');
    expect(LocalPrefs.instance.lastRoomCode, 'OLD1');
    expect(client.roomListLoading, isTrue);
    await client.disconnect();
    expect(client.roomListLoading, isFalse);
  });

  test('进房错误和顶号确认都立即结束等待，清理后允许新请求', () async {
    await client.connect(host);
    await requestJoin('BAD1');
    final failed = client.waitForRoom();
    reply({'type': 'error', 'message': '房间不存在'});
    await failed.timeout(const Duration(seconds: 2));
    expect(client.lastError, '房间不存在');
    client.clearError();
    await requestJoin('ABCD');
    final conflict = client.waitForRoom();
    reply({'type': 'reconnect_conflict', 'roomCode': 'ABCD', 'name': '小明'});
    await conflict.timeout(const Duration(seconds: 2));
    expect(client.lastError, isNull);
    expect(client.reconnectConflict?.roomCode, 'ABCD');
    client.clearReconnectConflict();
    expect(client.reconnectConflict, isNull);
  });

  test('进房中途断线无需继续等待服务器响应', () async {
    await client.connect(host);
    await requestJoin('ABCD');
    final result = expectLater(
      client.waitForRoom().timeout(const Duration(seconds: 2)),
      throwsA(predicate((e) => e.toString().contains('连接已断开'))),
    );
    await socket.close();
    await result;
  });
}
