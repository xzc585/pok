import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio/sfx.dart';
import '../audio/voice.dart';
import '../models/game_models.dart';
import '../net/ws_client.dart';
import '../storage/local_prefs.dart';
import '../update/app_update.dart';
import '../widgets/connection_control.dart';
import '../widgets/player_avatar.dart';
import 'table_screen.dart';

class LobbyScreen extends StatefulWidget {
  final PokClient client;

  const LobbyScreen({super.key, required this.client});

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> with WidgetsBindingObserver {
  final _nameCtrl = TextEditingController();
  final _roomCtrl = TextEditingController();
  final _chipsCtrl = TextEditingController(text: '1000');
  final _bbCtrl = TextEditingController(text: '10');
  final _maxRaiseCtrl = TextEditingController(text: '200');
  bool _allowPreflopRaise = false;
  int _roundHands = 0;
  bool _busy = false;
  bool _showAdvanced = false;
  bool _prefsReady = false;

  /// 正在主动进房时才允许跳转牌桌，避免离开后被推回
  bool _expectingTable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.client.addListener(_onClient);
    _nameCtrl.addListener(_onNameChanged);
    _roomCtrl.addListener(_onRoomChanged);
    _loadPrefs();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !widget.client.connected) {
      unawaited(widget.client.tryAutoReconnect());
    }
  }

  Future<void> _loadPrefs() async {
    await LocalPrefs.instance.load();
    if (!mounted) return;
    final nick = LocalPrefs.instance.nickname;
    final room = LocalPrefs.instance.lastRoomCode;
    final av = LocalPrefs.instance.avatarId;
    if (nick.isNotEmpty) _nameCtrl.text = nick;
    if (room.isNotEmpty) _roomCtrl.text = room;
    if (av != null) widget.client.avatarId = av;
    await widget.client.restorePersistedAvatar();
    if (!mounted) return;
    setState(() => _prefsReady = true);
  }

  void _onNameChanged() {
    final n = _nameCtrl.text.trim();
    if (n.isNotEmpty) LocalPrefs.instance.nickname = n;
  }

  void _onRoomChanged() {
    final r = _roomCtrl.text.trim();
    if (r.isNotEmpty) LocalPrefs.instance.lastRoomCode = r;
  }

  Future<void> _persistBeforeEnter() async {
    final n = _nameCtrl.text.trim();
    final r = _roomCtrl.text.trim();
    if (n.isNotEmpty) LocalPrefs.instance.nickname = n;
    if (r.isNotEmpty) LocalPrefs.instance.lastRoomCode = r;
    LocalPrefs.instance.avatarId = widget.client.avatarId;
  }

  Future<void> _onClient() async {
    // 进房等待器必须先看到响应，再由这里消费错误或顶号确认。
    if (!mounted || _busy) return;

    if (widget.client.kickMessage != null) {
      final msg = widget.client.kickMessage!;
      widget.client.clearKick();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      setState(() {});
    }

    if (widget.client.reconnectConflict != null) {
      final c = widget.client.reconnectConflict!;
      widget.client.clearReconnectConflict();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1A2E24),
          title: Text('顶号确认', style: TextStyle(color: const Color(0xFFC9A227))),
          content: Text(c.message, style: TextStyle(color: Colors.white)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消', style: TextStyle(color: Colors.white70)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('顶号进入',
                  style: TextStyle(color: Color(0xFFC9A227))),
            ),
          ],
        ),
      );
      if (mounted && ok == true) {
        await _run(() async {
          await _ensureConnected();
          widget.client.reconnectRoom(c.roomCode, c.name, force: true);
        });
      }
      return;
    }

    if (widget.client.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.client.lastError!)),
      );
      widget.client.clearError();
    } else {
      setState(() {});
    }
  }

  Future<void> _enterTableIfReady() async {
    if (!mounted || widget.client.room == null || !_expectingTable) return;
    _expectingTable = false;
    await _persistBeforeEnter();
    LocalPrefs.instance.lastRoomCode = widget.client.room!.roomCode;
    _roomCtrl.text = widget.client.room!.roomCode;
    Sfx.instance.join();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => TableScreen(client: widget.client)),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.client.removeListener(_onClient);
    _nameCtrl.removeListener(_onNameChanged);
    _roomCtrl.removeListener(_onRoomChanged);
    _nameCtrl.dispose();
    _roomCtrl.dispose();
    _chipsCtrl.dispose();
    _bbCtrl.dispose();
    _maxRaiseCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureConnected() async {
    if (widget.client.connected && !widget.client.connecting) return;
    await widget.client.connect();
    if (!mounted) throw Exception('已退出大厅');
    if (!widget.client.connected) {
      final error = widget.client.lastError ?? '连接失败';
      widget.client.clearError();
      throw Exception(error);
    }
  }

  void _finishRequest() {
    if (!mounted) return;
    setState(() => _busy = false);
    unawaited(_onClient());
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy || !mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _expectingTable = true;
    });
    try {
      unawaited(Sfx.instance.click());
      await job();
      if (!mounted) return;
      await widget.client.waitForRoom();
      if (!mounted ||
          widget.client.lastError != null ||
          widget.client.reconnectConflict != null) {
        return;
      }
      await _enterTableIfReady();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      _expectingTable = false;
      _finishRequest();
    }
  }

  Future<void> _showOnlineRooms() async {
    if (_busy) return;
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写昵称')),
      );
      return;
    }
    setState(() => _busy = true);
    unawaited(Sfx.instance.click());
    try {
      await _ensureConnected();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    } finally {
      _finishRequest();
    }

    if (!mounted) return;
    widget.client.listRooms();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xF0141E28),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.62,
            child: AnimatedBuilder(
              animation: widget.client,
              builder: (_, __) {
                final rooms = widget.client.roomList;
                final loading = widget.client.roomListLoading;
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '在线房间',
                              style: TextStyle(
                                color: const Color(0xFFFFD54F),
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '刷新',
                            onPressed: () {
                              Sfx.instance.click();
                              widget.client.listRooms();
                            },
                            icon: const Icon(Icons.refresh,
                                color: Color(0xFFE8D5A3)),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close,
                                color: Color(0xFFE8D5A3)),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '仅显示有人在线的房间；全员离线 5 分钟后房间会自动销毁',
                      style: TextStyle(
                          color: const Color(0xFF90A4AE), fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: loading && rooms.isEmpty
                          ? const Center(
                              child: CircularProgressIndicator(
                                  color: Color(0xFFC9A227)))
                          : rooms.isEmpty
                              ? Center(
                                  child: Text(
                                    '暂无在线房间，去创建一个吧',
                                    style: TextStyle(
                                        color: const Color(0xFFB0BEC5)),
                                  ),
                                )
                              : ListView.separated(
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 4, 12, 16),
                                  itemCount: rooms.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (_, i) =>
                                      _onlineRoomTile(ctx, rooms[i]),
                                ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
    widget.client.clearRoomList();
  }

  String _onlineRoomActionLabel(RoomListItem r) {
    final midHand = r.phase != 'waiting' && r.phase != 'hand_over';
    if (midHand) return '观战';
    if (!r.joinable) return '观战';
    return '加入';
  }

  Widget _onlineRoomTile(BuildContext sheetCtx, RoomListItem r) {
    final action = _onlineRoomActionLabel(r);
    return Material(
      color: const Color(0xFF1A2E24),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          Sfx.instance.click();
          Navigator.pop(sheetCtx);
          _roomCtrl.text = r.roomCode;
          LocalPrefs.instance.lastRoomCode = r.roomCode;
          await _run(() async {
            await _persistBeforeEnter();
            await _ensureConnected();
            // 服务端按昵称自动：重连 / 入座 / 观战
            widget.client.joinRoom(r.roomCode, _nameCtrl.text.trim(),
                spectate: action == '观战');
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 66,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0x332E7D32),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x66C9A227)),
                ),
                child: Text(
                  r.roomCode,
                  style: TextStyle(
                    color: const Color(0xFFC9A227),
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '房主 ${r.hostName} · ${r.phaseLabel}',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '在线 ${r.onlineCount} · 座位 ${r.playerCount}/${r.maxSeats} · 盲注 ${r.smallBlind}/${r.bigBlind}\n'
                      '${r.matchLabel} · 翻前${r.allowPreflopRaise ? '全员可加' : '仅大盲可加'} · 上限 ${r.maxRaise}',
                      style: TextStyle(
                          color: const Color(0xFF9BB59A), fontSize: 12),
                    ),
                  ],
                ),
              ),
              Text(
                action,
                style: TextStyle(
                  color: action == '加入'
                      ? const Color(0xFF81C784)
                      : const Color(0xFF90CAF9),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAvatar() async {
    if (_busy) return;
    unawaited(Sfx.instance.click());
    final id = await showAvatarPicker(
      context,
      widget.client.avatarId,
      onUpload: (b64, mime) async {
        await _ensureConnected();
        await widget.client.uploadAvatarAndPersist(b64, mime);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('头像已保存到本机，下次自动带上')),
          );
        }
      },
    );
    if (mounted && id != null) {
      widget.client.setAvatar(id);
      LocalPrefs.instance.avatarId = id;
      setState(() {});
    }
  }

  static const _presets = [
    ('快节奏', 500, 10, 100),
    ('经典', 1000, 10, 200),
    ('深筹码', 2000, 10, 400),
  ];

  void _preset((String, int, int, int) preset) {
    HapticFeedback.selectionClick();
    setState(() {
      _chipsCtrl.text = '${preset.$2}';
      _bbCtrl.text = '${preset.$3}';
      _maxRaiseCtrl.text = '${preset.$4}';
    });
  }

  void _join({bool spectate = false}) {
    final name = _nameCtrl.text.trim();
    final code = _roomCtrl.text.trim().toUpperCase();
    if (name.isEmpty || !RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) {
      _hint(name.isEmpty ? '请先填写昵称' : '请输入 6 位房间号');
      return;
    }
    _run(() async {
      await _persistBeforeEnter();
      await _ensureConnected();
      widget.client.joinRoom(code, name, spectate: spectate);
    });
  }

  void _hint(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _create() {
    final chips = int.tryParse(_chipsCtrl.text) ?? 0;
    final blind = int.tryParse(_bbCtrl.text) ?? 0;
    final cap = int.tryParse(_maxRaiseCtrl.text) ?? 0;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return _hint('请先填写昵称');
    if (chips < 100 || chips > 100000) return _hint('起始筹码应为 100 到 100000');
    if (blind < 2 || blind > 5000) return _hint('大盲注应为 2 到 5000');
    if (cap < blind || cap > 100000) return _hint('每轮加注上限应为 $blind 到 100000');
    _run(() async {
      await _persistBeforeEnter();
      await _ensureConnected();
      widget.client.createRoom(
          name: name,
          startingChips: chips,
          bigBlind: blind,
          maxRaise: cap,
          roundHands: _roundHands,
          allowPreflopRaise: _allowPreflopRaise);
    });
  }

  Widget _settings() {
    final bb = int.tryParse(_bbCtrl.text) ?? 0;
    final cap = int.tryParse(_maxRaiseCtrl.text) ?? 0;
    final levels = [
      for (int i = 1; i <= 4; i++) (bb * i).clamp(0, cap.clamp(0, 5000))
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0x40E5C477)),
        borderRadius: BorderRadius.circular(20),
        color: const Color(0x8010241C),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(
              child: Text('新建牌桌',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
          TextButton.icon(
            onPressed: _busy
                ? null
                : () => setState(() => _showAdvanced = !_showAdvanced),
            style:
                TextButton.styleFrom(foregroundColor: const Color(0xFFE8D5A3)),
            icon:
                Icon(_showAdvanced ? Icons.expand_less : Icons.tune, size: 17),
            label: Text(_showAdvanced ? '收起设置' : '自定义'),
          ),
        ]),
        Row(children: [
          for (final p in _presets) ...[
            if (p != _presets.first) const SizedBox(width: 6),
            Expanded(child: Builder(builder: (context) {
              final selected = _chipsCtrl.text == '${p.$2}' &&
                  _bbCtrl.text == '${p.$3}' &&
                  _maxRaiseCtrl.text == '${p.$4}';
              return Semantics(
                selected: selected,
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _preset(p),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    foregroundColor:
                        selected ? const Color(0xFFFFDB85) : Colors.white70,
                    backgroundColor:
                        selected ? const Color(0x21FFCE66) : Colors.transparent,
                    side: BorderSide(
                        color: selected
                            ? const Color(0xFFEBBD63)
                            : Colors.white24),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(p.$1,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13)),
                    Text('${p.$2 ~/ p.$3} BB',
                        style: const TextStyle(fontSize: 11)),
                  ]),
                ),
              );
            })),
          ],
        ]),
        const SizedBox(height: 14),
        Row(children: [
          const Text('翻前加注',
              style: TextStyle(color: Color(0xFFD0E4DB), fontSize: 13)),
          const SizedBox(width: 10),
          for (final all in [false, true]) ...[
            if (all) const SizedBox(width: 6),
            Expanded(
              child: Semantics(
                selected: _allowPreflopRaise == all,
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _allowPreflopRaise = all);
                        },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    backgroundColor: _allowPreflopRaise == all
                        ? const Color(0xFF255844)
                        : const Color(0x551F423A),
                    foregroundColor: _allowPreflopRaise == all
                        ? const Color(0xFFA3F4CA)
                        : Colors.white70,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: FittedBox(
                      child: Text(all ? '全员可加' : '仅大盲',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13))),
                ),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 6),
        Row(children: [
          for (final n in [0, 10, 20]) ...[
            if (n != 0) const SizedBox(width: 6),
            Expanded(
                child: Semantics(
              selected: _roundHands == n,
              child: TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        setState(() => _roundHands = n);
                      },
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  backgroundColor: _roundHands == n
                      ? const Color(0xFF255844)
                      : const Color(0x551F423A),
                  foregroundColor: _roundHands == n
                      ? const Color(0xFFA3F4CA)
                      : Colors.white70,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: FittedBox(
                    child: Text(matchTitle(n, 0),
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600))),
              ),
            )),
          ],
        ]),
        if (_roundHands != 0 && bb >= 2 && cap >= bb)
          Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                  _roundHands == 10
                      ? '固定盲注，每 10 手结算表决。继续保留筹码。'
                      : '每 5 手一档，大盲 ${levels.join(' → ')}。20 手后表决，继续保留筹码并恢复初始盲注。',
                  style: const TextStyle(
                      fontSize: 12, height: 1.5, color: Color(0xFFC2DACC)))),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          curve: Curves.easeOutCubic,
          child: _showAdvanced
              ? Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Column(children: [
                    _field(_chipsCtrl, '起始筹码', '1000'),
                    const SizedBox(height: 12),
                    _field(_bbCtrl, '大盲注', '10'),
                    const SizedBox(height: 12),
                    _field(_maxRaiseCtrl, '每轮累计加注上限', '200'),
                  ]),
                )
              : const SizedBox(width: double.infinity),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
              '筹码 ${_chipsCtrl.text}   ·   盲注 ${bb ~/ 2}/$bb   ·   每轮共用上限 ${_maxRaiseCtrl.text}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Color(0xFFB6CEBE))),
        ),
        ElevatedButton(
          onPressed: _busy ? null : _create,
          style: _primaryBtn(),
          child: const Text('创建房间'),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_prefsReady) {
      return const Scaffold(
        backgroundColor: Color(0xFF0B1F16),
        body:
            Center(child: CircularProgressIndicator(color: Color(0xFFC9A227))),
      );
    }
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-0.55, -0.85),
            radius: 1.45,
            colors: [Color(0xFF225740), Color(0xFF0D2A20), Color(0xFF081B15)],
          ),
        ),
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        const Expanded(
                            child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('POK',
                                style: TextStyle(
                                  fontFamily: 'serif',
                                  color: Color(0xFFF1C86F),
                                  fontSize: 40,
                                  height: 1.08,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 5,
                                )),
                            Text('德州扑克',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB8CDBF),
                                  letterSpacing: 4,
                                )),
                          ],
                        )),
                        ConnectionControl(
                            client: widget.client, enabled: !_busy),
                      ]),
                      const SizedBox(height: 22),
                      Row(children: [
                        Tooltip(
                          message: '换头像或上传照片',
                          child: Stack(children: [
                            PlayerAvatar(
                                avatarId: widget.client.avatarId,
                                localPath: widget.client.localAvatarPath,
                                size: 56,
                                onTap: _pickAvatar),
                            const Positioned(
                                right: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: CircleAvatar(
                                      backgroundColor: Color(0xFFE8C66C),
                                      radius: 10,
                                      child: Icon(Icons.edit,
                                          size: 12, color: Color(0xFF14281E))),
                                )),
                          ]),
                        ),
                        const SizedBox(width: 14),
                        Expanded(child: _field(_nameCtrl, '你的昵称', '自动记住昵称')),
                      ]),
                      const SizedBox(height: 18),
                      Row(children: [
                        Expanded(child: _field(_roomCtrl, '房间号', '输入 6 位房间号')),
                        const SizedBox(width: 10),
                        OutlinedButton(
                            onPressed: _busy ? null : () => _join(),
                            style: _outlineBtn(),
                            child: const Text('加入房间')),
                      ]),
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            TextButton.icon(
                              onPressed: _busy ? null : _showOnlineRooms,
                              style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFFE8D5A3)),
                              icon: const Icon(Icons.meeting_room_outlined,
                                  size: 18),
                              label: const Text('在线房间'),
                            ),
                            TextButton.icon(
                              onPressed:
                                  _busy ? null : () => _join(spectate: true),
                              style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFFB6D5C3)),
                              icon: const Icon(Icons.visibility_outlined,
                                  size: 17),
                              label: const Text('观战'),
                            ),
                          ]),
                      if (_busy)
                        const LinearProgressIndicator(
                            minHeight: 2, color: Color(0xFFE8C66C)),
                      const SizedBox(height: 10),
                      _settings(),
                      const SizedBox(height: 12),
                      _voicePicker(),
                      const SizedBox(height: 10),
                      const Text('原昵称优先回座，观战请用未入座的昵称。全员离线 5 分钟后房间解散。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: Color(0xFF9DB5A8), fontSize: 12)),
                      AppUpdateButton(enabled: !_busy),
                    ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  ButtonStyle _primaryBtn() => ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFFC9A227),
        foregroundColor: const Color(0xFF1A1200),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge!
            .copyWith(fontWeight: FontWeight.w700, fontSize: 16),
      );

  ButtonStyle _outlineBtn() => OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFE8D5A3),
        side: const BorderSide(color: Color(0xFFC9A227)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge!
            .copyWith(fontWeight: FontWeight.w600, fontSize: 15),
      );

  Widget _voicePicker() {
    return Material(
      color: const Color(0x3319271E),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0x33D6C087))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(children: [
          Expanded(
              child: InkWell(
            onTap: _showVoiceList,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('语音声线',
                        style:
                            TextStyle(color: Color(0xFFB1CCB9), fontSize: 11)),
                    const SizedBox(height: 3),
                    ValueListenableBuilder<String>(
                      valueListenable: Voice.instance.label,
                      builder: (_, label, __) => Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFFFFE1A8),
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                    ),
                  ]),
            ),
          )),
          IconButton(
              tooltip: '换一个',
              onPressed: Voice.instance.cycleNext,
              icon: const Icon(Icons.shuffle_rounded, size: 19)),
          TextButton(
            onPressed: Voice.instance.preview,
            style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFEAC983),
                minimumSize: const Size(44, 44)),
            child: const Text('试听'),
          ),
          TextButton(
              onPressed: _showVoiceList,
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFEAC983),
                  minimumSize: const Size(52, 44)),
              child: const Text('选声线')),
        ]),
      ),
    );
  }

  Future<void> _showVoiceList() async {
    Sfx.instance.click();
    await Voice.instance.init();
    await Voice.instance.refreshVoices();
    if (!mounted) return;
    final list = Voice.instance.voices;
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('声线加载中，请稍后再试')),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF122A1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('选择语音声线',
                        style: TextStyle(
                          color: const Color(0xFFC9A227),
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        )),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close, color: Color(0xFFE8D5A3)),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.45,
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final v = list[i];
                  final selected = (LocalPrefs
                              .instance.ttsVoiceKey.isNotEmpty &&
                          v['key'] == LocalPrefs.instance.ttsVoiceKey) ||
                      v['name'] == LocalPrefs.instance.ttsVoiceName ||
                      ((v['identifier'] ?? '').isNotEmpty &&
                          v['identifier'] == LocalPrefs.instance.ttsVoiceId);
                  return ListTile(
                    dense: true,
                    title: Text(
                      v['label'] ?? v['name'] ?? '',
                      style: TextStyle(
                        color:
                            selected ? const Color(0xFFC9A227) : Colors.white,
                        fontSize: 14,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(Icons.check, color: Color(0xFFC9A227))
                        : null,
                    onTap: () async {
                      await Voice.instance.setVoice(v);
                      await Voice.instance.preview();
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) setState(() {});
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, String hint) {
    final numeric = c == _chipsCtrl || c == _bbCtrl || c == _maxRaiseCtrl;
    final roomCode = c == _roomCtrl;
    return TextField(
      controller: c,
      readOnly: _busy,
      autocorrect: false,
      textCapitalization:
          roomCode ? TextCapitalization.characters : TextCapitalization.none,
      textInputAction: roomCode ? TextInputAction.go : TextInputAction.done,
      onSubmitted: roomCode ? (_) => _join() : null,
      onChanged: numeric ? (_) => setState(() {}) : null,
      style: TextStyle(color: Colors.white),
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      inputFormatters: numeric
          ? [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6)
            ]
          : roomCode
              ? [
                  FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
                  LengthLimitingTextInputFormatter(6)
                ]
              : [LengthLimitingTextInputFormatter(12)],
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Color(0xFFB8C9B0)),
        hintStyle: const TextStyle(color: Color(0x66FFFFFF)),
        filled: true,
        fillColor: const Color(0x33000000),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0x55C9A227)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFC9A227)),
        ),
      ),
    );
  }
}
