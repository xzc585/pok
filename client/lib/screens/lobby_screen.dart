import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../audio/sfx.dart';
import '../audio/voice.dart';
import '../models/game_models.dart';
import '../net/ws_client.dart';
import '../storage/local_prefs.dart';
import '../update/app_update.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(AppUpdate.check(context));
    });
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
    if (!mounted) return;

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
          title: Text('顶号确认',
              style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227))),
          content: Text(c.message,
              style: GoogleFonts.notoSansSc(color: Colors.white)),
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
      if (ok == true) {
        await _run(() async {
          await _ensureConnected();
          widget.client.reconnectRoom(c.roomCode, c.name, force: true);
          await _waitRoom();
        });
      }
      return;
    }

    if (widget.client.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.client.lastError!)),
      );
      widget.client.clearError();
      setState(() => _busy = false);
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
    if (widget.client.connected) {
      await widget.client.syncCustomAvatarToServer();
      return;
    }
    await widget.client.connect();
    if (!widget.client.connected) {
      throw Exception(widget.client.lastError ?? '连接失败');
    }
    await widget.client.syncCustomAvatarToServer();
  }

  Future<void> _waitRoom() async {
    final c = Completer<void>();
    void listener() {
      if (widget.client.room != null ||
          widget.client.lastError != null ||
          widget.client.reconnectConflict != null) {
        if (!c.isCompleted) c.complete();
      }
    }

    widget.client.addListener(listener);
    try {
      await c.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw Exception('进房超时，请检查网络');
    } finally {
      widget.client.removeListener(listener);
    }
    if (widget.client.reconnectConflict != null) return;
    if (widget.client.lastError != null) {
      throw Exception(widget.client.lastError);
    }
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _expectingTable = true;
    });
    try {
      await Sfx.instance.click();
      await job();
      await _enterTableIfReady();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      _expectingTable = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _doReconnect({bool force = false}) async {
    await _run(() async {
      if (_nameCtrl.text.trim().isEmpty || _roomCtrl.text.trim().isEmpty) {
        throw Exception('重连需要：昵称 + 房间号');
      }
      await _persistBeforeEnter();
      // 手动重连：先断开再连，避免旧连接卡住
      if (widget.client.connected) {
        await widget.client.disconnect(keepSession: true);
      }
      await _ensureConnected();
      widget.client.reconnectRoom(
        _roomCtrl.text.trim(),
        _nameCtrl.text.trim(),
        force: force,
      );
      await _waitRoom();
    });
  }

  Future<void> _showOnlineRooms() async {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写昵称')),
      );
      return;
    }
    await Sfx.instance.click();
    try {
      await _ensureConnected();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    }

    widget.client.listRooms();
    if (!mounted) return;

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
                              style: GoogleFonts.notoSansSc(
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
                      style: GoogleFonts.notoSansSc(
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
                                    style: GoogleFonts.notoSansSc(
                                        color: const Color(0xFFB0BEC5)),
                                  ),
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(
                                      12, 4, 12, 16),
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

  Widget _onlineRoomTile(BuildContext sheetCtx, RoomListItem r) {
    return Material(
      color: const Color(0xFF1A2E24),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: r.joinable
            ? () async {
                Sfx.instance.click();
                Navigator.pop(sheetCtx);
                _roomCtrl.text = r.roomCode;
                LocalPrefs.instance.lastRoomCode = r.roomCode;
                await _run(() async {
                  await _persistBeforeEnter();
                  await _ensureConnected();
                  widget.client.joinRoom(r.roomCode, _nameCtrl.text.trim());
                  await _waitRoom();
                });
              }
            : () {
                Sfx.instance.click();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      r.playerCount >= r.maxSeats
                          ? '房间已满'
                          : '牌局进行中，可用房间号+昵称重连，或等本局结束再加入',
                    ),
                  ),
                );
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0x332E7D32),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x66C9A227)),
                ),
                child: Text(
                  r.roomCode,
                  style: GoogleFonts.notoSansSc(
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
                      style: GoogleFonts.notoSansSc(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '在线 ${r.onlineCount}/${r.playerCount} · ${r.smallBlind}/${r.bigBlind} · 加注≤${r.maxRaise}',
                      style: GoogleFonts.notoSansSc(
                          color: const Color(0xFF9BB59A), fontSize: 12),
                    ),
                  ],
                ),
              ),
              Text(
                r.joinable ? '加入' : '旁观中',
                style: GoogleFonts.notoSansSc(
                  color: r.joinable
                      ? const Color(0xFF81C784)
                      : const Color(0xFF90A4AE),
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
    await Sfx.instance.click();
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
    if (id != null) {
      widget.client.setAvatar(id);
      LocalPrefs.instance.avatarId = id;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_prefsReady) {
      return const Scaffold(
        backgroundColor: Color(0xFF0B1F16),
        body: Center(child: CircularProgressIndicator(color: Color(0xFFC9A227))),
      );
    }

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.3),
            radius: 1.2,
            colors: [Color(0xFF1A4D3A), Color(0xFF0B1F16)],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 16),
                Text(
                  'POK',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.playfairDisplay(
                    color: const Color(0xFFC9A227),
                    fontSize: 56,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 8,
                  ),
                ),
                Text(
                  '德州扑克 · 昵称已记住 · 可一键重连',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.notoSansSc(
                    color: const Color(0xFFB8C9B0),
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 20),
                Center(
                  child: Column(
                    children: [
                      PlayerAvatar(
                        avatarId: widget.client.avatarId,
                        localPath: widget.client.localAvatarPath,
                        size: 72,
                        onTap: _pickAvatar,
                      ),
                      TextButton(
                        onPressed: _pickAvatar,
                        child: Text('换头像 / 上传照片',
                            style: GoogleFonts.notoSansSc(
                                color: const Color(0xFFE8D5A3))),
                      ),
                    ],
                  ),
                ),
                _field(_nameCtrl, '昵称（自动记住）', '下次打开仍是这个昵称'),
                const SizedBox(height: 10),
                _field(_roomCtrl, '房间号（自动记住上次）', '加入 / 重连时填写'),
                const SizedBox(height: 12),
                _voicePicker(),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () {
                    Sfx.instance.click();
                    setState(() => _showAdvanced = !_showAdvanced);
                  },
                  child: Text(
                    _showAdvanced ? '收起房间设置' : '房间设置（创建时生效）',
                    style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227)),
                  ),
                ),
                if (_showAdvanced) ...[
                  _field(_chipsCtrl, '起始筹码（默认1000）', '1000'),
                  const SizedBox(height: 8),
                  _field(_bbCtrl, '大盲注（默认10）', '10'),
                  const SizedBox(height: 8),
                  _field(_maxRaiseCtrl, '单次加注上限（默认200）', '200'),
                ],
                const SizedBox(height: 18),
                // 手动重连放显眼位置
                ElevatedButton.icon(
                  onPressed: _busy ? null : () => _doReconnect(),
                  icon: const Icon(Icons.refresh),
                  label: Text(_busy ? '重连中…' : '手动重连进房'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    textStyle: GoogleFonts.notoSansSc(
                        fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            if (_nameCtrl.text.trim().isEmpty) {
                              throw Exception('请输入昵称');
                            }
                            await _persistBeforeEnter();
                            await _ensureConnected();
                            widget.client.createRoom(
                              name: _nameCtrl.text.trim(),
                              startingChips: int.tryParse(_chipsCtrl.text),
                              bigBlind: int.tryParse(_bbCtrl.text),
                              maxRaise: int.tryParse(_maxRaiseCtrl.text),
                            );
                            await _waitRoom();
                          }),
                  style: _primaryBtn(),
                  child: Text(_busy ? '连接中…' : '创建房间'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            if (_nameCtrl.text.trim().isEmpty ||
                                _roomCtrl.text.trim().isEmpty) {
                              throw Exception('请输入昵称和房间号');
                            }
                            await _persistBeforeEnter();
                            await _ensureConnected();
                            widget.client.joinRoom(
                              _roomCtrl.text.trim(),
                              _nameCtrl.text.trim(),
                            );
                            await _waitRoom();
                          }),
                  style: _outlineBtn(),
                  child: const Text('加入房间（入座）'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            if (_nameCtrl.text.trim().isEmpty ||
                                _roomCtrl.text.trim().isEmpty) {
                              throw Exception('请输入昵称和房间号');
                            }
                            await _persistBeforeEnter();
                            await _ensureConnected();
                            widget.client.spectateRoom(
                              _roomCtrl.text.trim(),
                              _nameCtrl.text.trim(),
                            );
                            await _waitRoom();
                          }),
                  style: _outlineBtn(),
                  child: const Text('观战房间（牌局中也可进）'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _showOnlineRooms,
                  icon: const Icon(Icons.meeting_room_outlined),
                  label: const Text('加入在线房间'),
                  style: _outlineBtn(),
                ),
                const SizedBox(height: 12),
                Text(
                  '昵称会保存在本机；全员离线满 5 分钟房间自动销毁，有人在线则保留。',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.notoSansSc(
                    color: const Color(0xFF8FA88E),
                    fontSize: 12,
                  ),
                ),
              ],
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
        textStyle:
            GoogleFonts.notoSansSc(fontWeight: FontWeight.w700, fontSize: 16),
      );

  ButtonStyle _outlineBtn() => OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFE8D5A3),
        side: const BorderSide(color: Color(0xFFC9A227)),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle:
            GoogleFonts.notoSansSc(fontWeight: FontWeight.w600, fontSize: 15),
      );

  Widget _voicePicker() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x33000000),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x55C9A227)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '语音声线',
                  style: GoogleFonts.notoSansSc(
                    color: const Color(0xFFE8D5A3),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () async {
                  Sfx.instance.click();
                  await Voice.instance.preview();
                },
                child: Text('试听',
                    style: GoogleFonts.notoSansSc(
                        color: const Color(0xFFC9A227), fontSize: 13)),
              ),
            ],
          ),
          Text(
            Voice.instance.currentLabel,
            style: GoogleFonts.notoSansSc(
                color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    Sfx.instance.click();
                    await Voice.instance.cycleNext();
                    if (mounted) setState(() {});
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFE8D5A3),
                    side: const BorderSide(color: Color(0x66C9A227)),
                  ),
                  child: Text('换一个',
                      style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _showVoiceList(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFE8D5A3),
                    side: const BorderSide(color: Color(0x66C9A227)),
                  ),
                  child: Text('选声线',
                      style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showVoiceList() async {
    Sfx.instance.click();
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
                        style: GoogleFonts.notoSansSc(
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
                  final selected = (LocalPrefs.instance.ttsVoiceKey.isNotEmpty &&
                          v['key'] == LocalPrefs.instance.ttsVoiceKey) ||
                      v['name'] == LocalPrefs.instance.ttsVoiceName ||
                      ((v['identifier'] ?? '').isNotEmpty &&
                          v['identifier'] == LocalPrefs.instance.ttsVoiceId);
                  return ListTile(
                    dense: true,
                    title: Text(
                      v['label'] ?? v['name'] ?? '',
                      style: GoogleFonts.notoSansSc(
                        color: selected
                            ? const Color(0xFFC9A227)
                            : Colors.white,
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
    final numeric =
        label.contains('筹码') || label.contains('盲') || label.contains('加注');
    return TextField(
      controller: c,
      style: GoogleFonts.notoSansSc(color: Colors.white),
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      inputFormatters:
          numeric ? [FilteringTextInputFormatter.digitsOnly] : null,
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
