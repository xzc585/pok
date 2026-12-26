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
  late bool replyToPing;
  late int pings;

  void reply(JsonMap data) => socket.add(jsonEncode(data));

  Future<void> waitUntil(bool Function() ready) async {
    final done = Completer<void>();
    void check() {
      if (ready() && !done.isCompleted) done.complete();
    }

    client.addListener(check);
    try {
      check();
      await done.future.timeout(const Duration(seconds: 2));
    } finally {
      client.removeListener(check);
    }
  }

  void replyRoom({bool spectating = false, String code = 'ABCD'}) {
    reply({
      'type': 'room_state',
      'state': {
        'roomCode': code,
        'hostId': 'p1',
        'phase': 'waiting',
        'isSpectator': spectating,
      },
    });
  }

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
    replyRoom(spectating: spectating);
    await done;
    expect(client.roomReady, isTrue);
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
    replyToPing = true;
    pings = 0;
    server.listen((request) async {
      handshakes++;
      if (rejectNext) {
        rejectNext = false;
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }
      final peer = socket = await WebSocketTransformer.upgrade(request);
      peer.listen((raw) {
        final msg = jsonDecode(raw as String) as JsonMap;
        if (msg['type'] == 'ping') {
          pings++;
          if (replyToPing) peer.add(jsonEncode({'type': 'pong'}));
          return;
        }
        requests.add(msg);
      });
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
    replyRoom();
    await waitUntil(() => client.roomReady && !client.connecting);
  });

  test('观战断线按原房号恢复观战，不占座', () async {
    await enter(spectating: true);
    await client.disconnect(keepSession: true, stopAutoReconnect: false);
    final restored = requests.stream.first;
    final reconnect = client.tryAutoReconnect();
    final message = await restored.timeout(const Duration(seconds: 2));
    expect(message['type'], 'join_room');
    expect(message['roomCode'], 'ABCD');
    expect(message['spectate'], isTrue);
    replyRoom(spectating: true);
    await reconnect;
    expect(client.roomReady, isTrue);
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
    reply({'type': 'joined', 'roomCode': 'BAD1', 'playerId': 'stale'});
    replyRoom(code: 'BAD1');
    reply({'type': 'reconnect_conflict', 'roomCode': 'ABCD', 'name': '小明'});
    await conflict.timeout(const Duration(seconds: 2));
    expect(client.room, isNull);
    expect(client.playerId, isNull);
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

  test('已在线时主动换连接，等对应房间状态后才启用牌桌，不重复握手', () async {
    await enter();
    LocalPrefs.instance.nickname = '后来修改的昵称';
    final incoming = requests.stream.first;
    final retry = client.manualReconnect();
    expect(client.connecting, isTrue);
    expect(client.roomReady, isFalse);
    expect(client.manualReconnect(), same(retry));
    final message = await incoming.timeout(const Duration(seconds: 2));
    expect(message['type'], 'reconnect');
    expect(message['name'], '小明');
    expect(message['force'], isFalse);
    expect(handshakes, 2);
    replyRoom(code: 'WRONG');
    reply({'type': 'reconnected', 'playerId': 'p2'});
    await waitUntil(() => client.playerId == 'p2');
    expect(client.connected, isTrue);
    expect(client.roomReady, isFalse);
    expect(client.connecting, isTrue);
    final next = requests.stream.first;
    client.action('fold');
    replyRoom();
    await retry.timeout(const Duration(seconds: 2));
    expect(client.connecting, isFalse);
    expect(client.roomReady, isTrue);
    expect(client.connectionError, isNull);
    client.action('check');
    expect((await next.timeout(const Duration(seconds: 2)))['action'], 'check');
  });

  test('手动连接立即打断断线退避，取消原定重试', () async {
    await client.connect(host);
    final listing = requests.stream.first;
    client.listRooms();
    await listing.timeout(const Duration(seconds: 2));
    await socket.close();
    await waitUntil(() => !client.connected);
    final next = requests.stream.first;
    await client.manualReconnect().timeout(const Duration(milliseconds: 900));
    expect(
        (await next.timeout(const Duration(seconds: 2)))['type'], 'list_rooms');
    expect(client.connected, isTrue);
    expect(client.connectionError, isNull);
    expect(handshakes, 2);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(handshakes, 2);
  });

  for (final kind in ['error', 'reconnect_conflict']) {
    test('恢复被拒 $kind，保留离线牌局，不请求顶号', () async {
      await enter();
      final incoming = requests.stream.first;
      final retry = client.manualReconnect();
      final message = await incoming.timeout(const Duration(seconds: 2));
      expect(message['force'], isFalse);
      reply({'type': kind, 'message': '房间已解散'});
      await retry.timeout(const Duration(seconds: 2));
      expect(client.connected, isTrue);
      expect(client.roomReady, isFalse);
      expect(client.connecting, isFalse);
      expect(client.room?.roomCode, 'ABCD');
      expect(client.connectionError, contains('大厅'));
      expect(client.reconnectConflict, isNull);
      expect(client.lastError, isNull);
      final next = requests.stream.first;
      client.leaveRoom();
      expect((await next.timeout(const Duration(seconds: 2)))['type'],
          'leave_room');
      expect(client.connectionError, isNull);
    });
  }

  test('恢复中主动离房，忽略迟到的确认和状态', () async {
    await enter();
    final incoming = requests.stream.first;
    final retry = client.manualReconnect();
    await incoming.timeout(const Duration(seconds: 2));
    final left = requests.stream.first;
    client.leaveRoom();
    await retry.timeout(const Duration(seconds: 2));
    expect(
        (await left.timeout(const Duration(seconds: 2)))['type'], 'leave_room');
    reply({'type': 'reconnected', 'playerId': 'p2'});
    replyRoom();
    client.listRooms();
    reply({'type': 'room_list', 'rooms': []});
    await waitUntil(() => !client.roomListLoading);
    expect(client.playerId, isNull);
    expect(client.room, isNull);
    expect(client.roomReady, isFalse);
    expect(client.connecting, isFalse);
  });

  test('连接成功但房间未响应，超时后不会沿用旧状态', () async {
    client.dispose();
    client = PokClient(roomRestoreTimeout: const Duration(milliseconds: 250))
      ..autoReconnect = false;
    await enter();
    final incoming = requests.stream.first;
    final retry = client.manualReconnect();
    await incoming.timeout(const Duration(seconds: 2));
    await retry.timeout(const Duration(seconds: 2));
    expect(client.roomReady, isFalse);
    expect(client.connected, isFalse);
    expect(client.connecting, isFalse);
    expect(client.connectionError, contains('恢复房间超时'));
  });

  test('心跳不重绘牌桌，单次丢包不重连，连续静默才判掉线', () async {
    client.dispose();
    client = PokClient(heartbeatInterval: const Duration(milliseconds: 100))
      ..autoReconnect = false;
    await enter();
    final measured = Completer<void>();
    void onLatency() {
      if (client.latencyMs != null && !measured.isCompleted) {
        measured.complete();
      }
    }

    client.latency.addListener(onLatency);
    onLatency();
    await measured.future.timeout(const Duration(seconds: 2));
    expect(client.latencyMs, greaterThanOrEqualTo(0));
    var notifications = 0;
    client.addListener(() => notifications++);
    replyToPing = false;
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(client.connected, isTrue);
    expect(notifications, 0);
    expect(handshakes, 1);
    replyRoom();
    await waitUntil(() => !client.connected);
    expect(client.roomReady, isFalse);
    expect(client.latencyMs, isNull);
    expect(client.connectionError, contains('未响应'));
    expect(pings, greaterThanOrEqualTo(5));
  });
}
