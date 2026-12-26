import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../audio/voice.dart';
import '../config.dart';
import '../models/game_models.dart';
import '../storage/local_prefs.dart';

typedef JsonMap = Map<String, dynamic>;

class PokClient extends ChangeNotifier {
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  bool _intentionalClose = false;
  Future<void>? _connection;
  Timer? _roomListTimer;
  bool _reconnecting = false;
  int _reconnectAttempt = 0;

  String? playerId;
  String? lastError;
  String? kickMessage;
  RoomState? room;
  HandResult? lastHandResult;
  PropEvent? lastProp;
  /// 语音分片：base64 + mime（他人开麦时）
  ({int seat, String name, String data, String mime})? lastVoiceChunk;
  final Set<int> micOnSeats = {};
  /// 需要用户确认是否顶号
  ({String roomCode, String name, String message})? reconnectConflict;
  final List<ChatMessage> liveChat = [];
  /// 大厅「在线房间」列表
  List<RoomListItem> roomList = [];
  bool roomListLoading = false;
  bool connected = false;
  bool autoReconnect = true;
  String serverUrl = '';
  int avatarId = Random().nextInt(12);
  /// 本机自定义头像路径（持久化预览）
  String? localAvatarPath;
  /// 主动离开房间后忽略迟到的 room_state，防止大厅/牌桌来回跳
  bool _ignoreRoomState = false;

  Future<void> connect([String? host]) {
    // 手动进房和切回前台可能同时触发连接，复用同一次握手。
    return _connection ??= _open(host).whenComplete(() {
      _connection = null;
      if (!connected && _reconnecting) _scheduleReconnect('connect-fail');
    });
  }

  Future<void> _open(String? host) async {
    _intentionalClose = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await disconnect(keepSession: true, stopAutoReconnect: false);
    if (_intentionalClose) return;
    lastError = null;
    reconnectConflict = null;

    var url =
        (host ?? (serverUrl.isEmpty ? kDefaultServerHost : serverUrl)).trim();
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
            throw TimeoutException('连接超时：请确认手机网络能访问服务器 18080'),
      );
      if (_intentionalClose) {
        await socket.close();
        return;
      }
      _channel = IOWebSocketChannel(socket);
      connected = true;
      _reconnectAttempt = 0;
      notifyListeners();

      _sub = _channel!.stream.listen(
        _onMessage,
        onError: (e) {
          lastError = '连接错误: $e';
          connected = false;
          _stopRoomListLoading();
          notifyListeners();
          _scheduleReconnect('error');
        },
        onDone: () {
          connected = false;
          _stopRoomListLoading();
          notifyListeners();
          _scheduleReconnect('done');
        },
      );

      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        send({'type': 'ping'});
      });

      // 每次连接只同步一次头像，随后再发送创建/加入请求。
      await syncCustomAvatarToServer();
    } catch (e) {
      if (_intentionalClose) return;
      if (!_reconnecting) lastError = '无法连接服务器: $e';
      connected = false;
      notifyListeners();
    }
  }

  void _scheduleReconnect(String reason) {
    if (!autoReconnect ||
        _intentionalClose ||
        _connection != null ||
        _reconnectTimer != null) {
      return;
    }
    final delaySec = min(1 << _reconnectAttempt.clamp(0, 4), 16);
    _reconnectAttempt++;
    debugPrint('ws schedule reconnect ($reason) in ${delaySec}s');
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      _reconnectTimer = null;
      unawaited(tryAutoReconnect());
    });
  }

  /// 切回前台 / 掉线后自动重连；若曾在房间则尝试房间重连
  Future<void> tryAutoReconnect() async {
    if (!autoReconnect ||
        _intentionalClose ||
        _reconnecting ||
        _connection != null) {
      return;
    }
    if (connected) return;
    _reconnecting = true;
    try {
      await connect();
      if (!connected) return;
      final name = LocalPrefs.instance.nickname;
      // 大厅里记住的房号仅用于预填，不能据此自动回座。
      final activeRoom = room;
      if (activeRoom != null && name.isNotEmpty) {
        if (activeRoom.isSpectator) {
          spectateRoom(activeRoom.roomCode, name);
        } else {
          reconnectRoom(activeRoom.roomCode, name);
        }
      } else {
        listRooms();
      }
    } finally {
      _reconnecting = false;
    }
  }

  Future<void> disconnect({
    bool keepSession = false,
    bool stopAutoReconnect = true,
  }) async {
    if (stopAutoReconnect) {
      _intentionalClose = true;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
    }
    _pingTimer?.cancel();
    _pingTimer = null;
    _stopRoomListLoading();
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

  void joinRoom(String roomCode, String name, {bool spectate = false}) {
    _allowRoomState();
    send({
      'type': 'join_room',
      'roomCode': roomCode,
      'name': name,
      'avatarId': avatarId,
      if (spectate) 'spectate': true,
    });
  }

  void spectateRoom(String roomCode, String name) =>
      joinRoom(roomCode, name, spectate: true);

  void sitDown() => send({'type': 'sit_down'});

  void listRooms() {
    if (!connected) {
      _stopRoomListLoading();
      unawaited(tryAutoReconnect());
      return;
    }
    if (roomListLoading) return;
    roomListLoading = true;
    _roomListTimer = Timer(const Duration(seconds: 10), () {
      _stopRoomListLoading();
      lastError = '获取房间列表超时，请重试';
      notifyListeners();
    });
    notifyListeners();
    send({'type': 'list_rooms'});
  }

  void _stopRoomListLoading() {
    _roomListTimer?.cancel();
    _roomListTimer = null;
    roomListLoading = false;
  }

  void clearRoomList() {
    roomList = [];
    _stopRoomListLoading();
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

  /// 等待这次进房请求的结果。错误和顶号确认由大厅在请求结束后统一展示。
  Future<void> waitForRoom() async {
    final done = Completer<void>();
    void check() {
      if (done.isCompleted) return;
      if (room != null ||
          lastError != null ||
          reconnectConflict != null ||
          !connected) {
        done.complete();
      }
    }

    addListener(check);
    try {
      check();
      await done.future.timeout(const Duration(seconds: 12));
      if (!connected && lastError == null && kickMessage == null) {
        throw Exception('连接已断开，请重新进房');
      }
    } on TimeoutException {
      // 不让迟到的 room_state 被下一次进房请求误用。
      leaveRoom();
      throw Exception('进房超时，请检查网络');
    } finally {
      removeListener(check);
    }
  }

  void leaveRoom() {
    // 主动离开后忽略迟到的 room_state，避免大厅↔牌桌来回跳
    _ignoreRoomState = true;
    send({'type': 'leave_room'});
    playerId = null;
    room = null;
    lastHandResult = null;
    liveChat.clear();
    notifyListeners();
  }

  void _allowRoomState() {
    _stopRoomListLoading();
    _ignoreRoomState = false;
  }

  void addBot([String? name]) => send({
        'type': 'add_bot',
        if (name != null && name.isNotEmpty) 'name': name,
      });
  void removeBot(int seat) => send({'type': 'remove_bot', 'seat': seat});

  void setMic(bool on) => send({'type': 'mic', 'on': on});

  void sendVoiceChunk(String base64Data, {String mime = 'audio/mp4'}) => send({
        'type': 'voice_chunk',
        'data': base64Data,
        'mime': mime,
      });
  void startGame() => send({'type': 'start_game'});
  void ready() => send({'type': 'ready'});
  /// 会话结束后表决：continue / new_game（须全员一致）
  void sessionChoice(String choice) =>
      send({'type': 'session_choice', 'choice': choice});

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

  void chat(String text) {
    final voice = Voice.instance.getChatVoice()?.toJson();
    send({
      'type': 'chat',
      'text': text,
      if (voice != null && voice.isNotEmpty) 'voice': voice,
    });
  }

  void throwProp(int toSeat, String prop) =>
      send({'type': 'throw_prop', 'toSeat': toSeat, 'prop': prop});

  /// 补筹：入座后随时 +100（服务端校验）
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
          _intentionalClose = true;
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
          kickMessage = data['message'] as String? ?? '你已被顶号下线';
          playerId = null;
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
          _stopRoomListLoading();
          notifyListeners();
          break;
        case 'room_created':
        case 'joined':
        case 'reconnected':
          if (_ignoreRoomState) break;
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
          micOnSeats
            ..clear()
            ..addAll(room!.seats.where((s) => s.micOn).map((s) => s.seat));
          final listed = data['state'] is Map
              ? (data['state'] as JsonMap)['micOnSeats'] as List?
              : null;
          if (listed != null) {
            micOnSeats
              ..clear()
              ..addAll(listed.map((e) => e as int));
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
        case 'mic':
          final seat = data['seat'] as int? ?? -1;
          final on = data['on'] == true;
          if (seat >= 0) {
            if (on) {
              micOnSeats.add(seat);
            } else {
              micOnSeats.remove(seat);
            }
          }
          notifyListeners();
          break;
        case 'voice_chunk':
          lastVoiceChunk = (
            seat: data['seat'] as int? ?? -1,
            name: data['name'] as String? ?? '',
            data: data['data'] as String? ?? '',
            mime: data['mime'] as String? ?? 'audio/webm',
          );
          notifyListeners();
          break;
      }
    } catch (_) {
      lastError = '解析消息失败';
      notifyListeners();
    }
  }

  void clearVoiceChunk() {
    lastVoiceChunk = null;
  }
}
