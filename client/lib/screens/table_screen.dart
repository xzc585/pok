import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio/sfx.dart';
import '../audio/voice.dart';
import '../audio/voice_room.dart';
import '../config.dart';
import '../chat/bot_names.dart';
import '../chat/quick_chats.dart';
import '../models/game_models.dart';
import '../models/hand_strength.dart';
import '../net/ws_client.dart';
import '../storage/local_prefs.dart';
import '../widgets/action_bar.dart';
import '../widgets/countdown_ring.dart';
import '../widgets/connection_control.dart';
import '../widgets/table_felt.dart';
import '../widgets/hand_history_sheet.dart';
import '../widgets/player_interaction_sheet.dart';
import '../widgets/rebuy_sheet.dart';
import '../widgets/table_tools.dart';
import '../widgets/player_avatar.dart';
import '../widgets/playing_card.dart';
import '../widgets/prop_flight.dart';
import 'lobby_screen.dart';

class TableScreen extends StatefulWidget {
  final PokClient client;

  const TableScreen({super.key, required this.client});

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> with WidgetsBindingObserver {
  final _chatCtrl = TextEditingController();
  final _chatScroll = ScrollController();
  bool _showChat = false;
  bool _showRank = false;
  bool _showTools = false;
  final _history = HandHistory();
  final _prefs = LocalPrefs.instance;
  final _wasSpeaking = Voice.instance.enabled;
  final _wasPlaying = Sfx.instance.enabled;
  PropEvent? _flying;
  int? _lastHandNumber;
  int? _lastCurrentSeat;
  String? _lastChatId;
  HandStrength? _strength;
  String? _cardKey;
  HandResult? _result;
  int _actionErrorEpoch = 0;
  String? _notice;
  Timer? _noticeTimer;

  void _notify(String message) {
    if (!mounted || _leaving) return;
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  final Map<int, String?> _lastActions = {};
  final Map<int, String> _bubbles = {};
  final Map<int, Timer> _bubbleTimers = {};
  bool _leaving = false;

  /// 头像旁道具小窗（斗地主风格）
  SeatModel? _propMenuSeat;
  bool _sessionEndDialogOpen = false;
  bool _lastSessionEnded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    VoiceRoom.instance.bind(widget.client);
    widget.client.addListener(_onUpdate);
    final room = widget.client.room;
    _history.observe(room, widget.client.lastHandResult,
        online: widget.client.roomReady);
    Voice.instance.enabled = _wasSpeaking && _prefs.announceActions;
    Sfx.instance.enabled = _wasPlaying && _prefs.tableSounds;
    _lastHandNumber = room?.handNumber;
    _lastCurrentSeat = room?.currentSeat;
    _lastChatId = widget.client.liveChat.lastOrNull?.id;
    if (room != null) _readHand(room);
    for (final s in room?.seats ?? []) {
      _lastActions[s.seat] = s.lastAction;
    }
    final code = widget.client.room?.roomCode;
    if (code != null && code.isNotEmpty) {
      LocalPrefs.instance.lastRoomCode = code;
    }
  }

  void _readHand(RoomState room) {
    final seat = room.seats.where((s) => s.seat == room.yourSeat).firstOrNull;
    final cards =
        room.isSpectator || seat?.folded == true ? null : seat?.holeCards;
    final key = [if (cards != null) ...cards, ...room.communityCards]
        .map((c) => c.rank + c.suit)
        .join();
    if (key == _cardKey) return;
    _cardKey = key;
    _strength = HandStrength.evaluate(cards, room.communityCards);
  }

  void _goLobby() {
    if (_leaving || !mounted) return;
    _leaving = true;
    final current = ModalRoute.of(context);
    if (current != null && !current.isCurrent) {
      Navigator.of(context).popUntil((r) => r == current || r.isFirst);
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => LobbyScreen(client: widget.client)),
    );
  }

  void _onUpdate() {
    if (!mounted || _leaving) return;

    _history.observe(widget.client.room, widget.client.lastHandResult,
        online: widget.client.roomReady);
    if (widget.client.kickMessage != null) {
      final msg = widget.client.kickMessage!;
      widget.client.clearKick();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      _goLobby();
      return;
    }

    if (widget.client.lastError != null) {
      _sentReady = null;
      _pendingRebuy = null;
      _actionErrorEpoch++;
      _notify(widget.client.lastError!);
      widget.client.clearError();
    }

    if (widget.client.lastHandResult != null) {
      final r = widget.client.lastHandResult!;
      Sfx.instance.win();
      if (r.winners.isNotEmpty) {
        Voice.instance.win(r.winners.first.name);
      }
      _result = r;
      widget.client.clearHandResult();
    }

    final ended = widget.client.room?.sessionEnded == true;
    if (ended && !_lastSessionEnded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showSessionEndDialog());
      });
    }
    _lastSessionEnded = ended;

    if (widget.client.lastProp != null) {
      final p = widget.client.lastProp!;
      widget.client.clearProp();
      if (_prefs.showProps) {
        Sfx.instance.prop(p.prop);
        // 稍晚再播 TTS，避免与道具音效抢播放器/被截断
        Future<void>.delayed(const Duration(milliseconds: 480), () {
          if (mounted && !_leaving && _prefs.showProps) {
            Voice.instance.prop(p.fromName, p.label, to: p.toName);
          }
        });
        if (!MediaQuery.disableAnimationsOf(context)) _flying = p;
      }
    }

    if (widget.client.lastVoiceChunk != null) {
      final v = widget.client.lastVoiceChunk!;
      widget.client.clearVoiceChunk();
      if (_prefs.playVoiceChat && v.seat != widget.client.room?.yourSeat) {
        unawaited(VoiceRoom.instance.playChunk(v.data, v.mime));
      }
      return;
    }

    final room = widget.client.room;
    if (room == null) {
      _goLobby();
      return;
    }

    _rebuyUpdate(room);
    _scheduleReady(room);
    if (!widget.client.roomReady) {
      _showTools = false;
      _showChat = _showRank = false;
      _propMenuSeat = null;
      if (VoiceRoom.instance.micOn && !_micBusy) unawaited(_toggleMic());
    }
    if (room.phase != 'hand_over') _result = null;
    _readHand(room);

    // new hand deal sound
    if (_lastHandNumber != null && room.handNumber > _lastHandNumber!) {
      Sfx.instance.deal();
      Voice.instance.startGame();
    }
    _lastHandNumber = room.handNumber;

    // action sounds + 中文口播
    for (final s in room.seats) {
      final prev = _lastActions[s.seat];
      if (s.lastAction != null &&
          s.lastAction != prev &&
          s.lastAction != 'blind') {
        final mine = s.seat == room.yourSeat;
        Sfx.instance.action(
          s.lastAction,
          name: mine ? null : s.name,
          withVoice: true,
        );
      }
      _lastActions[s.seat] = s.lastAction;
    }

    // your turn
    if (room.currentSeat != null &&
        room.currentSeat == room.yourSeat &&
        room.currentSeat != _lastCurrentSeat &&
        room.legalActions != null) {
      if (_showChat) FocusManager.instance.primaryFocus?.unfocus();
      _propMenuSeat = null;
      _showTools = _showChat = _showRank = false;
      Sfx.instance.yourTurn();
      Voice.instance.yourTurn();
      HapticFeedback.mediumImpact();
    }
    _lastCurrentSeat = room.currentSeat;

    final last = widget.client.liveChat.lastOrNull;
    if (last != null && last.id != _lastChatId) {
      final m = widget.client.liveChat.last;
      _bubbles[m.seat] = m.text;
      _bubbleTimers.remove(m.seat)?.cancel();
      _bubbleTimers[m.seat] = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _bubbles.remove(m.seat));
      });
      Sfx.instance.chat();
      unawaited(Voice.instance.speakAs(
        m.text,
        ChatVoiceMeta.fromJson(m.voice),
      ));
      if (_showChat) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_chatScroll.hasClients) {
            _chatScroll.jumpTo(_chatScroll.position.maxScrollExtent);
          }
        });
      }
    }
    _lastChatId = last?.id;
    setState(() {});
  }

  Future<void> _showResult(HandResult result) async {
    if (!mounted) return;
    final text = result.winners
        .map((w) => '${w.name} +${w.amount}（${w.handRank}）')
        .join('\n');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2E24),
        scrollable: true,
        title: Text('本手结算 · 底池 ${result.pot}',
            style: TextStyle(color: const Color(0xFFC9A227))),
        content: Text(text.isEmpty ? '无人获胜' : text,
            style: TextStyle(color: Colors.white)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('好的', style: TextStyle(color: Color(0xFFC9A227))),
          ),
        ],
      ),
    );
  }

  Future<void> _showSessionEndDialog() async {
    if (!mounted || _sessionEndDialogOpen) return;
    final room = widget.client.room;
    if (room == null || !room.sessionEnded) return;
    _sessionEndDialogOpen = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return ListenableBuilder(
          listenable: widget.client,
          builder: (context, _) {
            final r = widget.client.room;
            if (r == null || !r.sessionEnded) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted && ModalRoute.isCurrentOf(ctx) == true) {
                  Navigator.of(ctx).pop();
                }
              });
              return const SizedBox.shrink();
            }
            final canVote = widget.client.roomReady &&
                r.yourSeat != null &&
                !r.isSpectator &&
                !_leaving;
            final list = List<RankingEntry>.from(r.ranking);
            list.sort((a, b) => b.net.compareTo(a.net));
            final by = r.sessionEndedBy;
            return AlertDialog(
              backgroundColor: const Color(0xFF1A2E24),
              title: Text(
                '本局结束 · 排行榜',
                style: TextStyle(
                  color: const Color(0xFFC9A227),
                  fontWeight: FontWeight.w700,
                ),
              ),
              content: SizedBox(
                width: 320,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        by != null && by.isNotEmpty
                            ? '$by 筹码归零，游戏结束。须全员一致选择后继续。'
                            : '有真人筹码归零，游戏结束。须全员一致选择后继续。',
                        style: TextStyle(
                          color: const Color(0xFFE8D5A3),
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (var i = 0; i < list.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 22,
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    color: const Color(0xFFE8D5A3),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  '${list[i].name}${list[i].isBot ? '（AI）' : ''}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              Text(
                                '净${list[i].net >= 0 ? '+' : ''}${list[i].net}',
                                style: TextStyle(
                                  color: list[i].net >= 0
                                      ? const Color(0xFF81C784)
                                      : const Color(0xFFE57373),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '筹${list[i].chips}',
                                style: TextStyle(
                                  color: const Color(0xFF9BB59A),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        '各人选择',
                        style: TextStyle(
                          color: const Color(0xFFC9A227),
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final v in r.sessionVotes)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${v.name}：${v.choiceLabel}',
                            style: TextStyle(
                              color: v.choice == null
                                  ? const Color(0xFF90A4AE)
                                  : Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (r.sessionVoteMismatch) ...[
                        const SizedBox(height: 8),
                        Text(
                          '选择不一致，请统一选择（可改选）',
                          style: TextStyle(
                            color: const Color(0xFFE57373),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        '已补 ${r.yourRebuyCount}/${r.maxRebuys} 次 · 每次 +${r.rebuyAmount}',
                        style: TextStyle(
                          color: const Color(0xFF9BB59A),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actionsAlignment: MainAxisAlignment.spaceBetween,
              actions: [
                if (canVote &&
                    _myChips(r) == 0 &&
                    r.yourRebuyCount < r.maxRebuys)
                  FilledButton(
                      onPressed: () => _showPayQrDialog(r),
                      child: Text('补筹 +${r.rebuyAmount}')),
                if (canVote)
                  TextButton(
                    onPressed: () {
                      Sfx.instance.click();
                      widget.client.sessionChoice('continue');
                    },
                    child: Text(
                      r.yourSessionChoice == 'continue' ? '已选·准备继续' : '准备继续',
                      style: TextStyle(
                        color: r.yourSessionChoice == 'continue'
                            ? const Color(0xFF81C784)
                            : const Color(0xFFC9A227),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (canVote)
                  TextButton(
                    onPressed: () {
                      Sfx.instance.click();
                      widget.client.sessionChoice('new_game');
                    },
                    child: Text(
                      r.yourSessionChoice == 'new_game' ? '已选·开新一局' : '开新一局',
                      style: TextStyle(
                        color: r.yourSessionChoice == 'new_game'
                            ? const Color(0xFF81C784)
                            : const Color(0xFFE8D5A3),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (!widget.client.roomReady)
                  ConnectionControl(client: widget.client, inRoom: true),
                if (!canVote)
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('关闭', style: TextStyle(color: Colors.white70)),
                  ),
              ],
            );
          },
        );
      },
    );
    _sessionEndDialogOpen = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!widget.client.connected) {
        unawaited(widget.client.tryAutoReconnect());
      }
    }
  }

  @override
  void dispose() {
    unawaited(VoiceRoom.instance.stop());
    WidgetsBinding.instance.removeObserver(this);
    widget.client.removeListener(_onUpdate);
    _history.dispose();
    _readyTimer?.cancel();
    _rebuyTimer?.cancel();
    Voice.instance.enabled = _wasSpeaking;
    Sfx.instance.enabled = _wasPlaying;
    _noticeTimer?.cancel();
    for (final timer in _bubbleTimers.values) {
      timer.cancel();
    }
    _chatCtrl.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  bool get _isHost {
    final r = widget.client.room;
    final id = widget.client.playerId;
    return r != null && id != null && r.hostId == id;
  }

  void _showRulesDialog() {
    final room = widget.client.room;
    final maxR = room?.settings.maxRaise ?? 200;
    final sb = room?.smallBlind ?? 5;
    final bb = room?.bigBlind ?? 10;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2E24),
        title: Text('玩法规则',
            style: TextStyle(
                color: const Color(0xFFC9A227), fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Text(
            '盲注 $sb/$bb · 每轮累计加注上限 $maxR\n\n'
            '【下注】\n'
            '翻牌前仅大盲位可以加注。翻牌后，每轮所有玩家共用 $maxR 的加注额度。'
            '加注至表示你本轮投入的总数，再付表示这次扣除的筹码。\n\n'
            '【封顶与全下】\n'
            '封顶会用完本轮剩余额度，有筹码下轮仍可行动。全下会投入你的全部剩余筹码。'
            '筹码不足时可全下跟注，只参加自己有份的底池结算。\n\n'
            '【比牌】\n'
            '从自己的两张底牌和公共牌中选最好的五张。金边标记当前最佳组合。'
            '从大到小依次为同花顺、四条、葫芦、同花、顺子、三条、两对、一对、高牌。\n\n'
            '【补筹】每次增加本桌初始筹码的一半，奇数向下取整。弃牌或全下后补筹不改变本手状态。\n\n'
            '【断线】\n'
            '掉线后点顶部重连，原倒计时继续。轮到你时已经离线则有 8 秒。'
            '超时会自动过牌，不能过牌时自动弃牌。',
            style: TextStyle(color: Colors.white, fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('知道了', style: TextStyle(color: Color(0xFFC9A227))),
          ),
        ],
      ),
    );
  }

  Future<void> _onAvatarTap(SeatModel s) async {
    final room = widget.client.room;
    if (room == null) return;
    unawaited(Sfx.instance.click());
    if (s.seat == room.yourSeat) {
      final id = await showAvatarPicker(
        context,
        widget.client.avatarId,
        onUpload: (b64, mime) async {
          await widget.client.uploadAvatarAndPersist(b64, mime);
          if (mounted) {
            _notify('头像已保存到本机，下次自动带上');
          }
        },
      );
      if (id != null) widget.client.setAvatar(id);
      return;
    }
    // 头像旁小气泡（斗地主风格）
    setState(() {
      _propMenuSeat = _propMenuSeat?.seat == s.seat ? null : s;
      if (_propMenuSeat != null) {
        _showChat = false;
        _showRank = false;
      }
    });
  }

  Future<void> _requestLeave() async {
    if (_leaving) return;
    if (_showTools || _showChat || _showRank || _propMenuSeat != null) {
      setState(() {
        _showChat = false;
        _showRank = _showTools = false;
        _propMenuSeat = null;
      });
      return;
    }
    final room = widget.client.room;
    if (room != null && !room.isSpectator && !room.isWaiting) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('离开牌桌？'),
          content: Text(widget.client.roomReady
              ? '本手还在进行。离席会放弃当前手牌，重新进入时可能只能观战。'
              : '返回大厅后将停止自动回座。需要时可用原昵称和房间号重新加入。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('留在牌桌')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('返回大厅')),
          ],
        ),
      );
      if (!mounted || leave != true || _leaving) return;
    }
    widget.client.leaveRoom();
    _goLobby();
  }

  bool _micBusy = false;

  Future<void> _toggleMic() async {
    if (_micBusy) return;
    setState(() => _micBusy = true);
    try {
      await VoiceRoom.instance.toggle();
      if (!mounted || !widget.client.roomReady) await VoiceRoom.instance.stop();
    } catch (e) {
      _notify('$e');
    } finally {
      if (mounted) setState(() => _micBusy = false);
    }
  }

  Widget _status(RoomState room, bool myTurn) {
    final current =
        room.seats.where((s) => s.seat == room.currentSeat).firstOrNull;
    final mic = VoiceRoom.instance.micOn;
    final active = room.seats
        .where((s) =>
            !s.isBot &&
            (s.seat == room.yourSeat
                ? mic
                : widget.client.micOnSeats.contains(s.seat)))
        .map((s) => s.name);
    final name = current == null ? '' : _displayName(current);
    final text = myTurn
        ? '轮到你行动'
        : current != null
            ? '等待 $name 行动'
            : room.phase == 'hand_over'
                ? '第 ${room.handNumber} 手结束'
                : _phaseLabel(room.phase);
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      height: 44,
      padding: const EdgeInsets.only(left: 12, right: 5),
      color: myTurn ? const Color(0xFF524424) : const Color(0xFF0C231C),
      child: Row(children: [
        if (room.actionDeadline != null && current != null) ...[
          TurnClock(
              deadline: room.actionDeadline!, seconds: room.actionTimeoutSec),
          const SizedBox(width: 8),
        ],
        Expanded(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: myTurn
                        ? const Color(0xFFFFE9A4)
                        : const Color(0xFFBAD9C7),
                    fontWeight: FontWeight.w700,
                    fontSize: myTurn ? 15 : 13))),
        if (_result != null && room.phase == 'hand_over')
          TextButton.icon(
            icon: const Icon(Icons.emoji_events_outlined, size: 16),
            label: const Text('看结算'),
            onPressed: () => _showResult(_result!),
            style:
                TextButton.styleFrom(foregroundColor: const Color(0xFFFFDD80)),
          )
        else if (!myTurn && _history.entries.isNotEmpty)
          IconButton(
              tooltip: '牌局回顾',
              onPressed: _openHistory,
              icon: const Icon(Icons.history_rounded,
                  color: Color(0xFFB7D2C0), size: 21))
        else if (active.isNotEmpty)
          Flexible(
              child: Text('${active.join('、')} 开麦',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(color: Color(0xFF80D6A6), fontSize: 11))),
        if (!room.isSpectator)
          IconButton(
            tooltip: mic ? '关闭麦克风' : '打开麦克风',
            onPressed: _micBusy ? null : _toggleMic,
            icon: Icon(mic ? Icons.mic : Icons.mic_off_outlined,
                color: mic ? const Color(0xFF9BF1BF) : const Color(0xFFE8D5A3),
                size: 21),
          ),
      ]),
    );
  }

  Widget _recovery() {
    final client = widget.client;
    return Container(
      color: const Color(0xFF3B2721),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      child: Row(children: [
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(client.connecting ? '正在同步牌局…' : '牌桌连接中断',
                style: const TextStyle(
                    color: Color(0xFFFFCF9A), fontWeight: FontWeight.w700)),
            Text(client.connectionError ?? '当前显示上次牌面，同步后可继续操作',
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
        )),
        const SizedBox(width: 6),
        ConnectionControl(client: client, inRoom: true),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.client.room;
    if (room == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final online = widget.client.roomReady;
    final myTurn = room.legalActions != null &&
        room.yourSeat != null &&
        room.currentSeat == room.yourSeat &&
        !room.isSpectator;
    final your = room.yourSeat ?? 0;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestLeave());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF103126), Color(0xFF061410)],
            ),
          ),
          child: SafeArea(
            child: Stack(children: [
              Column(children: [
                _topBar(room),
                Expanded(
                    child: Stack(fit: StackFit.expand, children: [
                  IgnorePointer(
                    ignoring: !online,
                    child: TableFelt(
                        room: room,
                        hand: _prefs.showStrength ? _strength : null,
                        result: _result,
                        bubbles: _bubbles,
                        seatBuilder: (s) => _seatChip(s, room)),
                  ),
                  if (_flying != null && !reduced)
                    PropFlightOverlay(
                      key: ObjectKey(_flying),
                      event: _flying!,
                      from:
                          seatAlignment(_flying!.fromSeat, your, room.maxSeats),
                      to: seatAlignment(_flying!.toSeat, your, room.maxSeats),
                      onDone: () {
                        if (mounted) setState(() => _flying = null);
                      },
                    ),
                  if (_propMenuSeat != null && online)
                    PlayerInteractionSheet(
                        key: ValueKey(_propMenuSeat!.id),
                        client: widget.client,
                        target: _propMenuSeat!,
                        onClose: () => setState(() => _propMenuSeat = null)),
                ])),
                if (!online)
                  _recovery()
                else ...[
                  _status(room, myTurn),
                  AnimatedSize(
                    alignment: Alignment.bottomCenter,
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 170),
                    curve: Curves.easeOutCubic,
                    child: room.isWaiting || room.isSpectator
                        ? _waitingBar(room)
                        : myTurn
                            ? ActionBar(
                                key: ValueKey(_actionErrorEpoch),
                                room: room,
                                enabled: online,
                                onAction: (a, {amount}) {
                                  if (!widget.client.roomReady || _leaving) {
                                    return;
                                  }
                                  if (!identical(widget.client.room, room)) {
                                    // A new snapshot can arrive between a tap
                                    // and the next frame. No action was sent.
                                    _actionErrorEpoch++;
                                    _notify('牌桌已刷新，本次操作未发送，请重新选择');
                                    return;
                                  }
                                  widget.client.action(a, amount: amount);
                                },
                              )
                            : const SizedBox(width: double.infinity),
                  ),
                ],
              ]),
              if (_showRank || _showChat)
                Positioned.fill(
                    child: GestureDetector(
                  onTap: () => setState(() {
                    _showRank = _showChat = false;
                  }),
                  child: const ColoredBox(color: Color(0x52000000)),
                )),
              if (_showRank) _rankPanel(room),
              if (_showChat && online) _chatPopover(keyboard),
              if (_showTools)
                Positioned.fill(
                    child: TableTools(
                  room: room,
                  onClose: _closeTools,
                  onRules: () {
                    _closeTools();
                    _showRulesDialog();
                  },
                  onHistory: _openHistory,
                  onInvite: () => _invite(room),
                  autoReady: _autoReady,
                  onAutoReady: (value) => setState(() {
                    _autoReady = value;
                    _scheduleReady(room);
                  }),
                  onChange: () => setState(() {
                    if (!_prefs.showProps) _flying = null;
                  }),
                )),
              if (_notice != null)
                Positioned(
                  top: 52,
                  left: 16,
                  right: 16,
                  child: IgnorePointer(
                      child: Center(
                          child: Material(
                    elevation: 4,
                    color: const Color(0xF42E3627),
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      child: Text(_notice!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xFFFFDB91))),
                    ),
                  ))),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  int _myChips(RoomState room) {
    final seat = room.yourSeat;
    if (seat == null) return -1;
    for (final s in room.seats) {
      if (s.seat == seat) return s.chips;
    }
    return -1;
  }

  void _closeTools() => setState(() => _showTools = false);

  void _openHistory() {
    setState(() {
      _showTools = _showChat = _showRank = false;
      _propMenuSeat = null;
    });
    showHandHistorySheet(context, _history);
  }

  Future<void> _invite(RoomState room) async {
    _closeTools();
    final invite =
        '来 POK 一起打牌！房间号 ${room.roomCode}，盲注 ${room.smallBlind}/${room.bigBlind}，'
        '初始 ${room.settings.startingChips} 筹码。打开 App 或 http://$kDefaultServerHost/ 输入房号加入或观战。';
    try {
      await Clipboard.setData(ClipboardData(text: invite));
      _notify('邀请信息已复制，粘贴给好友即可');
    } catch (_) {
      _notify('复制失败，房间号 ${room.roomCode}');
    }
  }

  bool _rebuyBusy = false;
  bool _rebuySheetOpen = false;
  Timer? _rebuyTimer;
  int? _pendingRebuy;
  Future<void> _showPayQrDialog(RoomState room) async {
    if (_rebuyBusy ||
        _rebuySheetOpen ||
        _leaving ||
        !widget.client.roomReady ||
        room.yourSeat == null ||
        room.isSpectator) {
      return;
    }
    _rebuySheetOpen = true;
    final selected = await showModalBottomSheet<RoomState>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF0E2A22),
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => RebuySheet(client: widget.client, initial: room));
    _rebuySheetOpen = false;
    if (selected == null || !mounted || _leaving || !widget.client.roomReady) {
      return;
    }
    final current = widget.client.room;
    if (current == null ||
        current.roomCode != selected.roomCode ||
        current.yourSeat != selected.yourSeat ||
        current.yourRebuyCount != selected.yourRebuyCount ||
        current.rebuyAmount != selected.rebuyAmount ||
        current.isSpectator ||
        _myChips(current) != _myChips(selected)) {
      _notify('筹码或座位已变化，请重新确认');
      return;
    }
    final reset = current.yourRebuyCount >= current.maxRebuys;
    if (reset &&
        (_myChips(current) != 0 ||
            (!current.isWaiting && !current.sessionEnded))) {
      return;
    }
    setState(() {
      _rebuyBusy = true;
      _pendingRebuy = reset ? null : current.yourRebuyCount;
    });
    _rebuyTimer?.cancel();
    _rebuyTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      if (_pendingRebuy != null) _notify('补筹结果尚未同步，请先核对余额');
      setState(() {
        _pendingRebuy = null;
        _rebuyBusy = false;
      });
    });
    Sfx.instance.click();
    widget.client.claimBrokeBonus();
  }

  void _rebuyUpdate(RoomState room) {
    if (!_rebuyBusy) return;
    final expected = _pendingRebuy;
    final added = expected != null && room.yourRebuyCount > expected;
    if (!widget.client.roomReady ||
        added ||
        (expected == null && room.yourRebuyCount == 0)) {
      _rebuyTimer?.cancel();
      _pendingRebuy = null;
      if (added) _notify('补筹成功 +${room.rebuyAmount} · 当前 ${_myChips(room)}');
      _rebuyTimer = Timer(const Duration(milliseconds: 850), () {
        if (mounted) setState(() => _rebuyBusy = false);
      });
    }
  }

  bool _autoReady = false;
  Timer? _readyTimer;
  int? _readyHand;
  int? _sentReady;
  bool _canReady(RoomState r) =>
      widget.client.roomReady &&
      !r.sessionEnded &&
      r.awaitingReady &&
      r.phase == 'hand_over' &&
      !r.isSpectator &&
      r.yourSeat != null &&
      !r.youReady &&
      _myChips(r) > 0;
  void _sendReady(RoomState r) {
    if (!_canReady(r) ||
        _sentReady == r.handNumber ||
        !identical(r, widget.client.room)) {
      return;
    }
    _readyTimer?.cancel();
    _readyTimer = null;
    setState(() => _sentReady = r.handNumber);
    widget.client.ready();
  }

  void _scheduleReady(RoomState room) {
    if (!room.awaitingReady || room.handNumber != _sentReady) _sentReady = null;
    if (room.sessionEnded ||
        !widget.client.roomReady ||
        room.isSpectator ||
        (room.phase == 'waiting' && (_lastHandNumber ?? 0) > 0)) {
      _autoReady = false;
    }
    if (!_autoReady ||
        !_canReady(room) ||
        _sentReady == room.handNumber ||
        _leaving) {
      _readyTimer?.cancel();
      _readyTimer = null;
      _readyHand = null;
      return;
    }
    if (_readyHand == room.handNumber && _readyTimer != null) return;
    _readyTimer?.cancel();
    _readyHand = room.handNumber;
    _readyTimer = Timer(const Duration(seconds: 4), () {
      _readyTimer = null;
      if (!mounted || _leaving || !_autoReady) return;
      final current = widget.client.room;
      if (current == null ||
          !_canReady(current) ||
          current.handNumber != _readyHand ||
          current.yourSeat != room.yourSeat) {
        return;
      }
      if (ModalRoute.isCurrentOf(context) != true ||
          _showTools ||
          _showRank ||
          _showChat ||
          _propMenuSeat != null ||
          (WidgetsBinding.instance.lifecycleState != null &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed)) {
        _scheduleReady(current);
        return;
      }
      _sendReady(current);
    });
  }

  Widget _topBar(RoomState room) {
    final offline = !widget.client.roomReady;
    final canRebuy =
        !offline && !_rebuyBusy && room.yourSeat != null && !room.isSpectator;
    final myChips = _myChips(room);
    final maxedBroke =
        canRebuy && myChips == 0 && room.yourRebuyCount >= room.maxRebuys;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            tooltip: '返回大厅',
            onPressed: _leaving ? null : _requestLeave,
            icon: const Icon(Icons.arrow_back, color: Color(0xFFE8D5A3)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: room.roomCode));
                    LocalPrefs.instance.lastRoomCode = room.roomCode;
                    Sfx.instance.click();
                    _notify('房间号已复制，大厅加入即可回座');
                  },
                  child: Text(
                    room.roomCode,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: offline
                          ? const Color(0xFFEF9A9A)
                          : const Color(0xFFC9A227),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  '${_phaseLabel(room.phase)} · ${room.smallBlind}/${room.bigBlind}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(color: const Color(0xFF9BB59A), fontSize: 11),
                ),
              ],
            ),
          ),
          ConnectionControl(client: widget.client, inRoom: true, compact: true),
          // 固定占位：始终渲染，仅改可用性，避免顶栏左右跳动
          IconButton(
            tooltip: _rebuyBusy
                ? '正在同步补筹'
                : !canRebuy
                    ? '入座后可补筹'
                    : maxedBroke
                        ? '已满，将开新一局'
                        : room.yourRebuyCount >= room.maxRebuys
                            ? '补筹已满 ${room.yourRebuyCount}/${room.maxRebuys}'
                            : '补筹 +${room.rebuyAmount}（${room.yourRebuyCount}/${room.maxRebuys}）',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
            onPressed: canRebuy
                ? () {
                    Sfx.instance.click();
                    _showPayQrDialog(room);
                  }
                : null,
            icon: Icon(
              Icons.monetization_on_outlined,
              color:
                  canRebuy ? const Color(0xFFFFD54F) : const Color(0x66E8D5A3),
            ),
          ),
          IconButton(
            tooltip: '牌桌工具',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
            onPressed: () {
              Sfx.instance.click();
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() {
                _propMenuSeat = null;
                _showChat = _showRank = false;
                _showTools = true;
              });
            },
            icon: const Icon(Icons.grid_view_rounded, color: Color(0xFFE8D5A3)),
          ),
          IconButton(
            tooltip: '积分榜',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
            onPressed: () {
              Sfx.instance.click();
              setState(() {
                _showRank = !_showRank;
                if (_showRank) _showChat = false;
              });
            },
            icon: Icon(Icons.leaderboard,
                color: _showRank
                    ? const Color(0xFFC9A227)
                    : const Color(0xFFE8D5A3)),
          ),
          if (!offline && !room.isSpectator)
            IconButton(
              tooltip: '快捷对话',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
              onPressed: () {
                Sfx.instance.click();
                setState(() {
                  _showChat = !_showChat;
                  if (_showChat) _showRank = false;
                });
              },
              icon: Icon(Icons.chat_bubble_outline,
                  color: _showChat
                      ? const Color(0xFFC9A227)
                      : const Color(0xFFE8D5A3)),
            ),
        ],
      ),
    );
  }

  /// 机器人展示名只加一次（AI），避免旧数据重复
  String _displayName(SeatModel s) {
    final n = s.name;
    if (!s.isBot) return n;
    if (n.endsWith('（AI）') || n.endsWith('(AI)')) return n;
    return '$n（AI）';
  }

  String _displayRankName(RankingEntry r) {
    final n = r.name;
    final base = (!r.isBot)
        ? n
        : (n.endsWith('（AI）') || n.endsWith('(AI)') ? n : '$n（AI）');
    return r.seated ? base : '$base·离';
  }

  String _phaseLabel(String phase) {
    switch (phase) {
      case 'waiting':
        return '等待开始';
      case 'preflop':
        return '翻牌前';
      case 'flop':
        return '翻牌';
      case 'turn':
        return '转牌';
      case 'river':
        return '河牌';
      case 'showdown':
        return '摊牌';
      case 'hand_over':
        return '结算中';
      default:
        return phase;
    }
  }

  Widget _waitingBar(RoomState room) {
    if (room.isSpectator) {
      final canSit = room.isWaiting &&
          !room.sessionEnded &&
          room.seats.length < room.maxSeats;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: const BoxDecoration(
          color: Color(0xE6102018),
          border: Border(top: BorderSide(color: Color(0x55C9A227))),
        ),
        child: Column(
          children: [
            Text(
              '👁 观战中（围观 ${room.spectatorCount}）· 看不到他人底牌',
              style: TextStyle(color: const Color(0xFFE8D5A3)),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: canSit
                    ? () {
                        Sfx.instance.click();
                        widget.client.sitDown();
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFC9A227),
                  foregroundColor: const Color(0xFF1A1200),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(
                  canSit ? '入座加入牌局' : '请等本局结束且有空位后再入座',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (room.sessionEnded) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: const BoxDecoration(
          color: Color(0xE6102018),
          border: Border(top: BorderSide(color: Color(0x55C9A227))),
        ),
        child: Column(
          children: [
            Text(
              '本局结束：请在排行榜中统一选择「准备继续」或「开新一局」',
              textAlign: TextAlign.center,
              style: TextStyle(color: const Color(0xFFE8D5A3)),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Sfx.instance.click();
                  unawaited(_showSessionEndDialog());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFC9A227),
                  foregroundColor: const Color(0xFF1A1200),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(
                  '打开排行榜表决',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final betweenHands = room.awaitingReady;
    final needReady = room.seats.where((s) => s.chips > 0).length;
    final readyCount = room.readySeats.length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: const BoxDecoration(
        color: Color(0xE6102018),
        border: Border(top: BorderSide(color: Color(0x55C9A227))),
      ),
      child: Column(
        children: [
          Text(
            betweenHands
                ? '准备进度  $readyCount / $needReady'
                : (_isHost ? '两人即可开始，长按机器人可移除' : '等待房主开始…'),
            textAlign: TextAlign.center,
            style: TextStyle(color: const Color(0xFFE8D5A3)),
          ),
          if (betweenHands) ...[
            if (_autoReady && _canReady(room) && _sentReady != room.handNumber)
              TextButton(
                  onPressed: () => setState(() {
                        _autoReady = false;
                        _scheduleReady(room);
                      }),
                  child: const Text('4 秒后自动准备 · 取消',
                      style: TextStyle(color: Color(0xFFFFD881)))),
            const SizedBox(height: 8),
            Text(
              _result == null || _result!.winners.isEmpty
                  ? '全员准备后自动开下一手'
                  : _result!.winners
                      .map((w) => '${w.name} +${w.amount} · ${w.handRank}')
                      .join('   '),
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF9BB59A),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: room.youReady || _sentReady == room.handNumber
                    ? null
                    : () {
                        Sfx.instance.click();
                        if (_myChips(room) == 0) {
                          _showPayQrDialog(room);
                        } else {
                          _sendReady(room);
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFC9A227),
                  foregroundColor: const Color(0xFF1A1200),
                  disabledBackgroundColor: const Color(0xFF556B2F),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(
                  room.youReady
                      ? '已准备，等待其他人…'
                      : _sentReady == room.handNumber
                          ? '正在准备…'
                          : _myChips(room) == 0
                              ? (room.yourRebuyCount >= room.maxRebuys
                                  ? '补筹已满 · 查看详情'
                                  : '补筹 +${room.rebuyAmount}')
                              : '准备下一手',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ] else if (_isHost) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: room.seats.length >= room.maxSeats
                        ? null
                        : () {
                            Sfx.instance.click();
                            _pickAndAddBot(room);
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFE8D5A3),
                      side: const BorderSide(color: Color(0xFFC9A227)),
                    ),
                    child: const Text('添加机器人'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: room.seats.length >= 2
                        ? () {
                            Sfx.instance.deal();
                            widget.client.startGame();
                          }
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFC9A227),
                      foregroundColor: const Color(0xFF1A1200),
                    ),
                    child: const Text('开始游戏'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _seatChip(SeatModel s, RoomState room) {
    final active = room.currentSeat == s.seat;
    final isYou = s.seat == room.yourSeat;
    final cards = s.holeCards;
    return GestureDetector(
      onTap: !room.isSpectator && !isYou ? () => _onAvatarTap(s) : null,
      onLongPress: _isHost && s.isBot && room.isWaiting
          ? () async {
              unawaited(Sfx.instance.click());
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: const Color(0xFF1A2E24),
                  title: Text('移除机器人',
                      style: TextStyle(color: const Color(0xFFC9A227))),
                  content: Text('确定移除 ${_displayName(s)}？',
                      style: TextStyle(color: Colors.white70)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('移除',
                          style: TextStyle(color: Color(0xFFC9A227))),
                    ),
                  ],
                ),
              );
              if (ok == true) widget.client.removeBot(s.seat);
            }
          : null,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        width: isYou ? 130 : 115,
        padding: const EdgeInsets.fromLTRB(5, 5, 5, 4),
        decoration: BoxDecoration(
          color: s.folded ? const Color(0xED202822) : const Color(0xF4142C24),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: active
                ? const Color(0xFFFFDA74)
                : isYou
                    ? const Color(0xFFB29355)
                    : const Color(0x553C7D63),
            width: 1.5,
          ),
          boxShadow: [
            if (active)
              const BoxShadow(color: Color(0x88F9C859), blurRadius: 13)
            else
              const BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 5,
                  offset: Offset(0, 3)),
          ],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            PlayerAvatar(
              avatarId: s.avatarId,
              avatarUrl: s.avatarUrl,
              localPath: isYou ? widget.client.localAvatarPath : null,
              size: 30,
              offline: !s.connected,
              micOn: s.isBot
                  ? null
                  : isYou
                      ? VoiceRoom.instance.micOn
                      : widget.client.micOnSeats.contains(s.seat),
              onTap: room.isSpectator ? null : () => _onAvatarTap(s),
            ),
            const SizedBox(width: 5),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(_displayName(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: s.folded ? Colors.white54 : Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 11)),
                  Row(children: [
                    if (s.isDealer) _badge('D', const Color(0xFFFFD374)),
                    if (s.isSmallBlind) _badge('SB', const Color(0xFF90CAF9)),
                    if (s.isBigBlind) _badge('BB', const Color(0xFFEEA9A9)),
                    Expanded(
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('${s.chips}',
                                  style: const TextStyle(
                                      color: Color(0xFFFFDF87),
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold)),
                            ))),
                  ]),
                ])),
          ]),
          if (room.phase != 'waiting') ...[
            const SizedBox(height: 4),
            Opacity(
                opacity: s.folded ? .42 : 1,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 2; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      PlayingCardWidget(
                        key: ValueKey((room.handNumber, i)),
                        card:
                            cards != null && cards.length > i ? cards[i] : null,
                        highlighted: _prefs.showStrength &&
                            isYou &&
                            cards != null &&
                            cards.length > i &&
                            (_strength?.contains(cards[i]) ?? false),
                        width: isYou ? 37 : 27,
                        order: i,
                      ),
                    ],
                  ],
                )),
          ],
          const SizedBox(height: 3),
          FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                !s.connected
                    ? '已断线'
                    : room.awaitingReady && room.isSeatReady(s.seat)
                        ? '已准备'
                        : s.folded
                            ? '已弃牌'
                            : room.phase == 'waiting'
                                ? (isYou ? '我的座位' : '已入座')
                                : [
                                    if (s.lastAction != null)
                                      s.lastAction == 'all_in' && !s.allIn
                                          ? '封顶'
                                          : _actionLabel(s.lastAction!),
                                    if (s.bet > 0) '${s.bet}',
                                    if (s.lastAction == null && s.bet == 0)
                                      active ? '行动中' : '等待',
                                  ].join(' '),
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: !s.connected
                        ? const Color(0xFFFF9388)
                        : active
                            ? const Color(0xFFFFD36E)
                            : s.folded
                                ? Colors.white54
                                : const Color(0xFFA9D8BD)),
              )),
        ]),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(right: 3),
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      child: Text(text,
          style: const TextStyle(
              color: Colors.black87, fontSize: 8, fontWeight: FontWeight.w700)),
    );
  }

  String _actionLabel(String a) {
    switch (a) {
      case 'fold':
        return '弃牌';
      case 'check':
        return '过牌';
      case 'call':
        return '跟注';
      case 'raise':
        return '加注';
      case 'all_in':
        return '全下';
      case 'blind':
        return '盲注';
      default:
        return a;
    }
  }

  Widget _rankPanel(RoomState room) {
    final list = List<RankingEntry>.from(
      room.ranking.isNotEmpty
          ? room.ranking
          : room.seats.map(
              (s) => RankingEntry(
                seat: s.seat,
                name: s.name,
                avatarId: s.avatarId,
                chips: s.chips,
                net: s.chips,
                totalBuyIn: 0,
                isBot: s.isBot,
                connected: s.connected,
                seated: true,
              ),
            ),
    );
    list.sort((a, b) => b.net.compareTo(a.net));

    return Positioned(
      top: 56,
      bottom: 12,
      left: 12,
      child: Align(
          alignment: Alignment.topLeft,
          child: Material(
            color: const Color(0xF0122018),
            borderRadius: BorderRadius.circular(12),
            child: Container(
                width: 220,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x55C9A227)),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('生涯积分榜（离开不清除）',
                          style: TextStyle(
                              color: const Color(0xFFC9A227),
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      const SizedBox(height: 4),
                      Text('净分=兑现+当前筹码-买入',
                          style: TextStyle(
                              color: const Color(0xFF9BB59A), fontSize: 10)),
                      const SizedBox(height: 8),
                      for (var i = 0; i < list.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 22,
                                child: Text('${i + 1}',
                                    style: TextStyle(
                                        color: const Color(0xFFE8D5A3))),
                              ),
                              PlayerAvatar(
                                  avatarId: list[i].avatarId,
                                  size: 26,
                                  offline: !list[i].connected),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _displayRankName(list[i]),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: Colors.white, fontSize: 12),
                                ),
                              ),
                              Text(
                                '${list[i].net >= 0 ? '+' : ''}${list[i].net}',
                                style: TextStyle(
                                    color: list[i].net >= 0
                                        ? const Color(0xFF81C784)
                                        : const Color(0xFFE57373),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                )),
          )),
    );
  }

  Widget _chatPopover(double keyboard) {
    final msgs = widget.client.liveChat;
    final recent = msgs.length > 12 ? msgs.sublist(msgs.length - 12) : msgs;
    return Positioned(
        top: 6,
        bottom: keyboard + 4,
        right: 10,
        left: 10,
        child: Align(
          alignment: Alignment.topRight,
          child: Material(
            color: const Color(0xF014241C),
            elevation: 8,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: 300,
              constraints: const BoxConstraints(maxHeight: 360),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x66C9A227)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('快捷对话',
                          style: TextStyle(
                            color: const Color(0xFFC9A227),
                            fontWeight: FontWeight.w700,
                          )),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _showChat = false),
                        icon: const Icon(Icons.close,
                            size: 18, color: Colors.white54),
                      ),
                    ],
                  ),
                  Flexible(
                    flex: 12,
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final t in kQuickChats)
                            ActionChip(
                              label: Text(
                                t,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: const Color(0xFFE8D5A3),
                                ),
                              ),
                              backgroundColor: const Color(0x33202820),
                              side: const BorderSide(color: Color(0x44C9A227)),
                              onPressed: () =>
                                  _sendChatText(t, closeAfter: true),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    flex: 11,
                    child: ListView.builder(
                      controller: _chatScroll,
                      padding: EdgeInsets.zero,
                      itemCount: recent.length,
                      itemBuilder: (_, i) {
                        final m = recent[i];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${m.name}: ${m.text}',
                            style: TextStyle(
                                color: const Color(0xFFE0E0E0), fontSize: 12),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _chatCtrl,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13),
                          maxLength: 60,
                          decoration: InputDecoration(
                            hintText: '自定义一句…',
                            hintStyle:
                                const TextStyle(color: Color(0x66FFFFFF)),
                            counterText: '',
                            filled: true,
                            fillColor: const Color(0x33000000),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8)),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 10),
                          ),
                          onSubmitted: (_) => _sendChat(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _sendChat,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFC9A227),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('发送'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ));
  }

  void _sendChatText(String t, {bool closeAfter = false}) {
    final text = t.trim();
    if (text.isEmpty) return;
    Sfx.instance.click();
    widget.client.chat(text);
    _chatCtrl.clear();
    if (closeAfter && mounted) setState(() => _showChat = false);
  }

  void _sendChat() => _sendChatText(_chatCtrl.text, closeAfter: true);

  Future<void> _pickAndAddBot(RoomState room) async {
    final used = room.seats.map((s) => s.name).toSet();
    final available =
        kBotNamePool.where((n) => !used.contains(n)).toList(growable: false);
    final options = available.isEmpty ? <String>['神秘人'] : available;
    final picked = await showModalBottomSheet<String>(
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
                    child: Text('选择机器人名字',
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
            for (final n in options)
              ListTile(
                title: Text(n, style: TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(ctx, n),
              ),
            ListTile(
              title: Text('随机一个',
                  style: TextStyle(color: const Color(0xFFE8D5A3))),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null) return;
    widget.client.addBot(picked.isEmpty ? null : picked);
  }
}
