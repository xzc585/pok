import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import '../models/game_models.dart';
import '../storage/local_prefs.dart';

typedef JsonMap = Map<String, dynamic>;

class PokClient extends ChangeNotifier {
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _pingTimer;

  String? playerId;
  String? lastError;
  String? kickMessage;
  RoomState? room;
  HandResult? lastHandResult;
  PropEvent? lastProp;
  /// 需要用户确认是否顶号
  ({String roomCode, String name, String message})? reconnectConflict;
  final List<ChatMessage> liveChat = [];
  /// 大厅「在线房间」列表
  List<RoomListItem> roomList = [];
  bool roomListLoading = false;
  bool connected = false;
  String serverUrl = '';
  int avatarId = Random().nextInt(12);
  /// 本机自定义头像路径（持久化预览）
  String? localAvatarPath;
  /// 主动离开房间后忽略迟到的 room_state，防止大厅/牌桌来回跳
  bool _ignoreRoomState = false;

  Future<void> connect([String? host]) async {
    await disconnect(keepSession: true);
    lastError = null;
    reconnectConflict = null;

    var url = (host ?? kDefaultServerHost).trim();
    if (!url.startsWith('ws://') && !url.startsWith('wss://')) {
      if (!url.contains('/')) {
        url = 'ws://$url/ws';
      } else {
        url = 'ws://$url';
      }
    } else if (!url.endsWith('/ws')) {
      url = url.replaceAll(RegExp(r'/$'), '');
      url = '$url/ws';
    }

    serverUrl = url;
    try {
      final socket = await WebSocket.connect(url).timeout(
        const Duration(seconds: 10),
        onTimeout: () =>
            throw TimeoutException('连接超时：请确认手机网络能访问服务器 8080'),
      );
      _channel = IOWebSocketChannel(socket);
      connected = true;
      notifyListeners();

      _sub = _channel!.stream.listen(
        _onMessage,
        onError: (e) {
          lastError = '连接错误: $e';
          connected = false;
          notifyListeners();
        },
        onDone: () {
          connected = false;
          notifyListeners();
        },
      );

      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        send({'type': 'ping'});
      });

      // 每次连上后把本机自定义头像重新挂到当前会话
      unawaited(syncCustomAvatarToServer());
    } catch (e) {
      lastError = '无法连接服务器: $e';
      connected = false;
      notifyListeners();
    }
  }

  Future<void> disconnect({bool keepSession = false}) async {
    _pingTimer?.cancel();
    _pingTimer = null;
    await _sub?.cancel();
    _sub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    connected = false;
    if (!keepSession) {
      playerId = null;
      room = null;
      liveChat.clear();
    }
    notifyListeners();
  }

  void send(JsonMap msg) {
    if (_channel == null || !connected) return;
    _channel!.sink.add(jsonEncode(msg));
  }

  void createRoom({
    required String name,
    int? startingChips,
    int? bigBlind,
    int? maxRaise,
  }) {
    _allowRoomState();
    send({
      'type': 'create_room',
      'name': name,
      'avatarId': avatarId,
      if (startingChips != null) 'startingChips': startingChips,
      if (bigBlind != null) 'bigBlind': bigBlind,
      if (maxRaise != null) 'maxRaise': maxRaise,
    });
  }

  void joinRoom(String roomCode, String name) {
    _allowRoomState();
    send({
      'type': 'join_room',
      'roomCode': roomCode,
      'name': name,
      'avatarId': avatarId,
    });
  }

  void listRooms() {
    roomListLoading = true;
    notifyListeners();
    send({'type': 'list_rooms'});
  }

  void clearRoomList() {
    roomList = [];
    roomListLoading = false;
    notifyListeners();
  }

  void reconnectRoom(String roomCode, String name, {bool force = false}) {
    _allowRoomState();
    send({
      'type': 'reconnect',
      'roomCode': roomCode,
      'name': name,
      'avatarId': avatarId,
      'force': force,
    });
  }

  void clearReconnectConflict() {
    reconnectConflict = null;
    notifyListeners();
  }

  void leaveRoom() {
    // 主动离开后忽略迟到的 room_state，避免大厅↔牌桌来回跳
    _ignoreRoomState = true;
    send({'type': 'leave_room'});
    room = null;
    lastHandResult = null;
    liveChat.clear();
    notifyListeners();
  }

  void _allowRoomState() {
    _ignoreRoomState = false;
  }

  void addBot() => send({'type': 'add_bot'});
  void removeBot(int seat) => send({'type': 'remove_bot', 'seat': seat});
  void startGame() => send({'type': 'start_game'});
  void ready() => send({'type': 'ready'});

  void action(String action, {int? amount}) {
    final msg = <String, dynamic>{'type': 'action', 'action': action};
    if (amount != null) msg['amount'] = amount;
    send(msg);
  }

  void setAvatar(int id) {
    avatarId = id.clamp(0, 11);
    localAvatarPath = null;
    LocalPrefs.instance.avatarId = avatarId;
    // 选默认头像时清掉自定义图
    LocalPrefs.instance.clearCustomAvatar();
    send({'type': 'set_avatar', 'avatarId': avatarId});
    notifyListeners();
  }

  void uploadAvatar(String base64Data, String mime) {
    send({
      'type': 'upload_avatar',
      'data': base64Data,
      'mime': mime,
    });
  }

  /// 上传并写入本机，下次打开自动恢复
  Future<void> uploadAvatarAndPersist(String base64Data, String mime) async {
    try {
      final bytes = base64Decode(base64Data);
      await LocalPrefs.instance.saveCustomAvatar(bytes, mime: mime);
      localAvatarPath = await LocalPrefs.instance.customAvatarLocalPath();
    } catch (_) {}
    uploadAvatar(base64Data, mime);
    notifyListeners();
  }

  /// 从本机恢复自定义头像预览，并在已连接时重新上传到服务器
  Future<void> restorePersistedAvatar() async {
    localAvatarPath = await LocalPrefs.instance.customAvatarLocalPath();
    notifyListeners();
    await syncCustomAvatarToServer();
  }

  Future<void> syncCustomAvatarToServer() async {
    if (!connected) return;
    final b64 = await LocalPrefs.instance.loadCustomAvatarBase64();
    if (b64 == null || b64.isEmpty) return;
    uploadAvatar(b64, LocalPrefs.instance.avatarMime);
  }

  void chat(String text) => send({'type': 'chat', 'text': text});

  void throwProp(int toSeat, String prop) =>
      send({'type': 'throw_prop', 'toSeat': toSeat, 'prop': prop});

  /// 破产小彩蛋：仅服务端在筹码为 0 时发放 100
  void claimBrokeBonus() => send({'type': 'broke_bonus'});

  void clearError() {
    lastError = null;
    notifyListeners();
  }

  void clearKick() {
    kickMessage = null;
    notifyListeners();
  }

  void clearHandResult() {
    lastHandResult = null;
    notifyListeners();
  }

  void clearProp() {
    lastProp = null;
    notifyListeners();
  }

  void _onMessage(dynamic raw) {
    try {
      final data = jsonDecode(raw as String) as JsonMap;
      final type = data['type'] as String?;
      switch (type) {
        case 'pong':
          break;
        case 'error':
          lastError = data['message'] as String? ?? '未知错误';
          notifyListeners();
          break;
        case 'kicked':
          _ignoreRoomState = true;
          kickMessage = data['message'] as String? ?? '你已被顶号下线';
          room = null;
          connected = false;
          notifyListeners();
          break;
        case 'reconnect_conflict':
          reconnectConflict = (
            roomCode: data['roomCode'] as String? ?? '',
            name: data['name'] as String? ?? '',
            message: data['message'] as String? ?? '是否顶号？',
          );
          notifyListeners();
          break;
        case 'room_list':
          roomList = (data['rooms'] as List? ?? [])
              .map((e) => RoomListItem.fromJson(e as JsonMap))
              .toList();
          roomListLoading = false;
          notifyListeners();
          break;
        case 'room_created':
        case 'joined':
        case 'reconnected':
          playerId = data['playerId'] as String?;
          reconnectConflict = null;
          notifyListeners();
          break;
        case 'room_state':
          if (_ignoreRoomState) break;
          room = RoomState.fromJson(data['state'] as JsonMap);
          if (room!.chat.isNotEmpty) {
            liveChat
              ..clear()
              ..addAll(room!.chat);
          }
          notifyListeners();
          break;
        case 'hand_result':
          lastHandResult = HandResult.fromJson(data['result'] as JsonMap);
          notifyListeners();
          break;
        case 'chat':
          final m = ChatMessage.fromJson(data['message'] as JsonMap);
          liveChat.add(m);
          if (liveChat.length > 80) {
            liveChat.removeRange(0, liveChat.length - 80);
          }
          notifyListeners();
          break;
        case 'prop':
          lastProp = PropEvent.fromJson(data);
          notifyListeners();
          break;
      }
    } catch (_) {
      lastError = '解析消息失败';
      notifyListeners();
    }
  }
}
