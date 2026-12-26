import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../audio/voice.dart';
import '../config.dart';
import '../models/game_models.dart';
import '../storage/local_prefs.dart';

typedef JsonMap = Map<String, dynamic>;

class PokClient extends ChangeNotifier {
  PokClient({
    this.heartbeatInterval = const Duration(seconds: 6),
    this.roomRestoreTimeout = const Duration(seconds: 10),
  });

  final Duration heartbeatInterval;
  final Duration roomRestoreTimeout;
  WebSocket? _socket;
  StreamSubscription? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  bool _intentionalClose = false;
  Completer<void>? _connection;
  Completer<void>? _restoring;
  Timer? _roomListTimer;
  int _reconnectAttempt = 0;
  String? _roomName;
  String? _requestedRoomCode;
  bool _roomSynced = false;
  String? _connectionError;
  final _latency = ValueNotifier<int?>(null);
  Stopwatch? _pingClock;
  int _unansweredPings = 0;

  bool get connecting => _connection != null;
  bool get roomReady => connected && room != null && _roomSynced;
  String? get connectionError => _connectionError;
  ValueListenable<int?> get latency => _latency;
  int? get latencyMs => _latency.value;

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

  Future<void> connect([String? host]) => _startConnection(host: host);

  /// 即使旧连接看起来还在线，也立即重建。不会并行打开多个连接。
  Future<void> manualReconnect() => _startConnection(reconnect: true);

  Future<void> tryAutoReconnect() {
    if (!autoReconnect || _intentionalClose || connected) {
      return _connection?.future ?? Future.value();
    }
    return _startConnection(reconnect: true);
  }

  Future<void> _startConnection({String? host, bool reconnect = false}) {
    final current = _connection;
    if (current != null) return current.future;
    final attempt = _connection = Completer<void>();
    _intentionalClose = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectionError = null;
    lastError = null;
    reconnectConflict = null;
    unawaited(_open(attempt, host, reconnect));
    return attempt.future;
  }

  Future<void> _open(
    Completer<void> attempt,
    String? host,
    bool reconnect,
  ) async {
    try {
      final closing = _closeSocket();
      notifyListeners();
      await closing;
      if (_connection != attempt) return;

      var url =
          (host ?? (serverUrl.isEmpty ? kDefaultServerHost : serverUrl)).trim();
      if (!url.startsWith('ws://') && !url.startsWith('wss://')) {
        url = 'ws://$url';
      }
      if (!url.endsWith('/ws')) {
        url = "${url.replaceFirst(RegExp(r'/$'), '')}/ws";
      }
      serverUrl = url;
      final opening = WebSocket.connect(url);
      final socket = await opening.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          // Future.timeout 不会取消底层握手，清理超时后才建好的连接。
          unawaited(opening.then<void>((s) => s.close()).catchError((_) {}));
          throw TimeoutException('连接超时');
        },
      );
      if (_connection != attempt) {
        await socket.close();
        return;
      }

      _socket = socket;
      connected = true;
      _sub = socket.listen(
        (raw) {
          if (_socket == socket) _onMessage(raw);
        },
        onError: (_) {
          if (_socket == socket) _connectionLost('网络连接异常');
        },
        onDone: () {
          if (_socket == socket) _connectionLost('连接已断开');
        },
      );
      _pingTimer = Timer.periodic(heartbeatInterval, (_) => _heartbeat());
      _heartbeat();
      await syncCustomAvatarToServer();
      if (_socket != socket) return;

      final activeRoom = room;
      if (activeRoom != null) {
        await _restoreRoom(activeRoom);
      } else {
        _reconnectAttempt = 0;
        if (reconnect) listRooms();
      }
    } catch (e) {
      if (_connection != attempt) return;
      _connectionError =
          e is TimeoutException ? '连接超时，请检查网络' : '无法连接服务器，请检查网络后重试';
      if (!reconnect) lastError = _connectionError;
      await _closeSocket();
    } finally {
      if (_connection == attempt) {
        _connection = null;
        if (!connected && (reconnect || room != null)) {
          _scheduleReconnect();
        }
        attempt.complete();
        notifyListeners();
      }
    }
  }

  Future<void> _restoreRoom(RoomState previous) async {
    // 仅恢复主动进入的房间。预填昵称和房号可能已被改过。
    final name = _roomName ?? LocalPrefs.instance.nickname;
    if (name.isEmpty) {
      _connectionError = '未找到昵称，请返回大厅重新加入';
      return;
    }
    final pending = _restoring = Completer<void>();
    if (previous.isSpectator) {
      spectateRoom(previous.roomCode, name);
    } else {
      reconnectRoom(previous.roomCode, name);
    }
    await pending.future.timeout(roomRestoreTimeout, onTimeout: () {
      if (_restoring == pending) _connectionLost('恢复房间超时');
    });
  }

  void _finishRestore() {
    _restoring?.complete();
    _restoring = null;
  }

  void _rejectRestore(String message) {
    _connectionError = '$message，请返回大厅重新加入';
    _ignoreRoomState = true;
    _finishRestore();
  }

  void _heartbeat() {
    if (!connected) return;
    // 连续三轮既无 pong 也无业务数据才重连，避免偶发丢包触发断线弃牌。
    if (_unansweredPings >= 3) {
      _connectionLost('服务器长时间未响应');
      return;
    }
    if (_pingClock != null) _latency.value = null;
    _pingClock = Stopwatch()..start();
    _unansweredPings++;
    send({'type': 'ping'});
  }

  void _connectionLost(String message) {
    _connectionError = message;
    unawaited(_closeSocket());
    _scheduleReconnect();
    notifyListeners();
  }

  void _scheduleReconnect() {
    if (!autoReconnect ||
        _intentionalClose ||
        connecting ||
        _reconnectTimer != null) {
      return;
    }
    final delaySec = 1 << _reconnectAttempt.clamp(0, 4);
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      _reconnectTimer = null;
      unawaited(tryAutoReconnect());
    });
  }

  Future<void> _closeSocket() async {
    // 先隔离旧连接，防止它的迟到消息或 onDone 影响新连接。
    final socket = _socket;
    final sub = _sub;
    _socket = null;
    _sub = null;
    connected = false;
    _roomSynced = false;
    _finishRestore();
    _pingTimer?.cancel();
    _pingTimer = null;
    _pingClock = null;
    _unansweredPings = 0;
    _latency.value = null;
    _stopRoomListLoading();
    try {
      // 正常断开给服务端留出释放在线状态的时间，假死时不无限等。
      await Future.wait([
        if (socket != null) socket.close(),
        if (sub != null) sub.cancel(),
      ]).timeout(const Duration(milliseconds: 600));
    } catch (_) {}
  }

  Future<void> disconnect({
    bool keepSession = false,
    bool stopAutoReconnect = true,
  }) async {
    if (stopAutoReconnect) _intentionalClose = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connection?.complete();
    _connection = null;
    _connectionError = null;
    final closing = _closeSocket();
    if (!keepSession) {
      playerId = null;
      room = null;
      _roomName = null;
      _requestedRoomCode = null;
      liveChat.clear();
    }
    notifyListeners();
    await closing;
  }

  @override
  void dispose() {
    _intentionalClose = true;
    _reconnectTimer?.cancel();
    _connection?.complete();
    _connection = null;
    unawaited(_closeSocket());
    _latency.dispose();
    super.dispose();
  }

  void send(JsonMap msg) {
    if (_socket == null || !connected) return;
    if (_socket!.readyState != WebSocket.open) {
      _connectionLost('连接已断开');
      return;
    }
    if (room != null &&
        !roomReady &&
        !const {
          'ping',
          'upload_avatar',
          'join_room',
          'reconnect',
          'leave_room',
        }.contains(msg['type'])) {
      return;
    }
    try {
      _socket!.add(jsonEncode(msg));
    } on WebSocketException {
      _connectionLost('连接已断开');
    }
  }

  void createRoom({
    required String name,
    bool allowPreflopRaise = false,
    int roundHands = 0,
    int? startingChips,
    int? bigBlind,
    int? maxRaise,
  }) {
    _allowRoomState(name);
    send({
      'type': 'create_room',
      if (allowPreflopRaise) 'allowPreflopRaise': true,
      if (roundHands == 10 || roundHands == 20) 'roundHands': roundHands,
      'name': name,
      'avatarId': avatarId,
      if (startingChips != null) 'startingChips': startingChips,
      if (bigBlind != null) 'bigBlind': bigBlind,
      if (maxRaise != null) 'maxRaise': maxRaise,
    });
  }

  void joinRoom(String roomCode, String name, {bool spectate = false}) {
    _allowRoomState(name, roomCode);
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
    _allowRoomState(name, roomCode);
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
      if (roomReady ||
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
    _finishRestore();
    _roomSynced = false;
    _roomName = null;
    _requestedRoomCode = null;
    _connectionError = null;
    reconnectConflict = null;
    playerId = null;
    room = null;
    lastHandResult = null;
    liveChat.clear();
    notifyListeners();
  }

  void _allowRoomState(String name, [String? roomCode]) {
    _stopRoomListLoading();
    _roomName = name;
    _requestedRoomCode = roomCode?.trim().toUpperCase();
    _ignoreRoomState = false;
  }

  bool _acceptRoom(String? code) =>
      !_ignoreRoomState &&
      (code == null ||
          _requestedRoomCode == null ||
          code == _requestedRoomCode);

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

  /// 每次按本桌初始筹码的一半补充，发放和记账由服务端决定。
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
  }

  void clearProp() {
    lastProp = null;
  }

  void _onMessage(dynamic raw) {
    try {
      final data = jsonDecode(raw as String) as JsonMap;
      final type = data['type'] as String?;
      if (type != null) _unansweredPings = 0;
      switch (type) {
        case 'pong':
          final clock = _pingClock;
          _pingClock = null;
          if (clock != null) _latency.value = clock.elapsedMilliseconds;
          break;
        case 'error':
          final message = data['message'] as String? ?? '未知错误';
          if (_restoring != null) {
            _rejectRestore(message);
          } else {
            lastError = message;
          }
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
          _roomName = null;
          _requestedRoomCode = null;
          unawaited(_closeSocket());
          notifyListeners();
          break;
        case 'reconnect_conflict':
          if (!_acceptRoom(data['roomCode'] as String?)) break;
          if (_restoring != null) {
            _rejectRestore('该昵称已在线');
            notifyListeners();
            break;
          }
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
          final code = data['roomCode'] as String?;
          if (!_acceptRoom(code)) break;
          _requestedRoomCode ??= code;
          playerId = data['playerId'] as String?;
          reconnectConflict = null;
          notifyListeners();
          break;
        case 'room_state':
          if (_ignoreRoomState) break;
          final next = RoomState.fromJson(data['state'] as JsonMap);
          if (!_acceptRoom(next.roomCode)) break;
          _requestedRoomCode = next.roomCode;
          room = next;
          _roomSynced = true;
          _connectionError = null;
          _reconnectAttempt = 0;
          _finishRestore();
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
