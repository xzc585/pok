import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../audio/sfx.dart';
import '../audio/voice.dart';
import '../audio/voice_room.dart';
import '../chat/bot_names.dart';
import '../chat/quick_chats.dart';
import '../models/game_models.dart';
import '../net/ws_client.dart';
import '../storage/local_prefs.dart';
import '../widgets/action_bar.dart';
import '../widgets/countdown_ring.dart';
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
  PropEvent? _flying;
  int? _lastHandNumber;
  int? _lastCurrentSeat;
  int _lastChatLen = 0;
  final Map<int, String?> _lastActions = {};
  Timer? _tick;
  int _secondsLeft = 0;
  double _countdownProgress = 1;
  final Map<int, String> _bubbles = {};
  Timer? _bubbleClear;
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
    _lastHandNumber = room?.handNumber;
    _lastCurrentSeat = room?.currentSeat;
    _lastChatLen = widget.client.liveChat.length;
    for (final s in room?.seats ?? []) {
      _lastActions[s.seat] = s.lastAction;
    }
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) => _updateCountdown());
    _updateCountdown();
    final code = widget.client.room?.roomCode;
    if (code != null && code.isNotEmpty) {
      LocalPrefs.instance.lastRoomCode = code;
    }
  }

  void _updateCountdown() {
    final room = widget.client.room;
    final deadline = room?.actionDeadline;
    final total = (room?.actionTimeoutSec ?? 30).toDouble();
    if (deadline == null || room == null) {
      if (_secondsLeft != 0 || _countdownProgress != 1) {
        setState(() {
          _secondsLeft = 0;
          _countdownProgress = 1;
        });
      }
      return;
    }
    final leftMs = deadline - DateTime.now().millisecondsSinceEpoch;
    final sec = (leftMs / 1000).ceil().clamp(0, room.actionTimeoutSec);
    final progress = (leftMs / (total * 1000)).clamp(0.0, 1.0);
    if (sec != _secondsLeft || (progress - _countdownProgress).abs() > 0.01) {
      setState(() {
        _secondsLeft = sec;
        _countdownProgress = progress;
      });
    }
  }

  void _goLobby() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _tick?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => LobbyScreen(client: widget.client)),
    );
  }

  void _onUpdate() {
    if (!mounted || _leaving) return;

    if (widget.client.kickMessage != null) {
      final msg = widget.client.kickMessage!;
      widget.client.clearKick();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      _goLobby();
      return;
    }

    if (widget.client.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.client.lastError!)),
      );
      widget.client.clearError();
    }

    if (widget.client.lastHandResult != null) {
      final r = widget.client.lastHandResult!;
      Sfx.instance.win();
      if (r.winners.isNotEmpty) {
        Voice.instance.win(r.winners.first.name);
      }
      _showResult(r);
      widget.client.clearHandResult();
    }

    final ended = widget.client.room?.sessionEnded == true;
    if (ended && !_lastSessionEnded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showSessionEndDialog());
      });
    }
    if (!ended && _sessionEndDialogOpen && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      _sessionEndDialogOpen = false;
    }
    _lastSessionEnded = ended;

    if (widget.client.lastProp != null) {
      final p = widget.client.lastProp!;
      widget.client.clearProp();
      Sfx.instance.prop(p.prop);
      // 稍晚再播 TTS，避免与道具音效抢播放器/被截断
      Future<void>.delayed(const Duration(milliseconds: 480), () {
        Voice.instance.prop(p.fromName, p.label, to: p.toName);
      });
      setState(() => _flying = p);
    }

    if (widget.client.lastVoiceChunk != null) {
      final v = widget.client.lastVoiceChunk!;
      widget.client.clearVoiceChunk();
      if (v.seat != widget.client.room?.yourSeat) {
        unawaited(VoiceRoom.instance.playChunk(v.data, v.mime));
      }
    }

    final room = widget.client.room;
    if (room == null) {
      _goLobby();
      return;
    }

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
      Sfx.instance.yourTurn();
      Voice.instance.yourTurn();
      HapticFeedback.mediumImpact();
    }
    _lastCurrentSeat = room.currentSeat;

    if (room.awaitingReady && !room.youReady) {
      // 轻提示一次即可，用 handNumber 防刷
    }

    // chat ping + 座位气泡
    if (widget.client.liveChat.length > _lastChatLen) {
      final m = widget.client.liveChat.last;
      _bubbles[m.seat] = m.text;
      _bubbleClear?.cancel();
      _bubbleClear = Timer(const Duration(seconds: 3), () {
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
    _lastChatLen = widget.client.liveChat.length;

    _updateCountdown();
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
        title: Text('本局结算',
            style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227))),
        content: Text(text.isEmpty ? '无人获胜' : text,
            style: GoogleFonts.notoSansSc(color: Colors.white)),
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
                if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
              });
              return const SizedBox.shrink();
            }
            final canVote =
                r.yourSeat != null && !r.isSpectator && !_leaving;
            final list = List<RankingEntry>.from(r.ranking);
            list.sort((a, b) => b.net.compareTo(a.net));
            final by = r.sessionEndedBy;
            return AlertDialog(
              backgroundColor: const Color(0xFF1A2E24),
              title: Text(
                '本局结束 · 排行榜',
                style: GoogleFonts.notoSansSc(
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
                        style: GoogleFonts.notoSansSc(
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
                                  style: GoogleFonts.notoSansSc(
                                    color: const Color(0xFFE8D5A3),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  '${list[i].name}${list[i].isBot ? '（AI）' : ''}',
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.notoSansSc(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              Text(
                                '净${list[i].net >= 0 ? '+' : ''}${list[i].net}',
                                style: GoogleFonts.notoSansSc(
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
                                style: GoogleFonts.notoSansSc(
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
                        style: GoogleFonts.notoSansSc(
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
                            style: GoogleFonts.notoSansSc(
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
                          style: GoogleFonts.notoSansSc(
                            color: const Color(0xFFE57373),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        '补筹 ${r.yourRebuyCount}/${r.maxRebuys} · 继续需筹码>0 或补筹',
                        style: GoogleFonts.notoSansSc(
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
                if (canVote)
                  TextButton(
                    onPressed: () {
                      Sfx.instance.click();
                      widget.client.sessionChoice('continue');
                    },
                    child: Text(
                      r.yourSessionChoice == 'continue' ? '已选·准备继续' : '准备继续',
                      style: GoogleFonts.notoSansSc(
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
                      style: GoogleFonts.notoSansSc(
                        color: r.yourSessionChoice == 'new_game'
                            ? const Color(0xFF81C784)
                            : const Color(0xFFE8D5A3),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (!canVote)
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('关闭',
                        style: GoogleFonts.notoSansSc(color: Colors.white70)),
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
    _tick?.cancel();
    _bubbleClear?.cancel();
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
            style: GoogleFonts.notoSansSc(
                color: const Color(0xFFC9A227), fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Text(
            '本房：$sb/$bb，单次加注上限 $maxR\n\n'
            '【ALL IN 与跟注】\n'
            '· ALL IN = 加到当次最大注（当前注额 + 上限 $maxR），不是无条件梭光全部筹码\n'
            '· 所有能行动的人都跟齐后：发下一张/下一组公共牌；河牌圈跟齐后直接比牌\n'
            '· 若其余玩家筹码都已打光、只剩你还能下注：自动发完五张公共牌并摊牌\n'
            '· 你加注 200、对方筹码不足：对方可跟注其全部剩余；多出来没人跟的部分退回给你；'
            '比牌时用边池结算（短码只参与自己押进的那部分底池）\n'
            '· 有人 ALL IN 时语音播报 ALL IN！\n\n'
            '【本房特色 · 与标准德州的差异】\n'
            '1. 翻前：中间位只能弃/跟，仅大盲可加注/ALL IN；有注不能过牌\n'
            '2. 翻牌起：所有人可加注\n'
            '3. 标准无限注的 ALL IN=押上全部剩余；本房 ALL IN=加满单次上限\n',
            style: GoogleFonts.notoSansSc(
                color: Colors.white, fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了', style: TextStyle(color: Color(0xFFC9A227))),
          ),
        ],
      ),
    );
  }

  Future<void> _onAvatarTap(SeatModel s) async {
    final room = widget.client.room;
    if (room == null) return;
    await Sfx.instance.click();
    if (s.seat == room.yourSeat) {
      final id = await showAvatarPicker(
        context,
        widget.client.avatarId,
        onUpload: (b64, mime) async {
          await widget.client.uploadAvatarAndPersist(b64, mime);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('头像已保存到本机，下次自动带上')),
            );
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

  Widget _propPopover(RoomState room) {
    final s = _propMenuSeat;
    if (s == null) return const SizedBox.shrink();
    final your = room.yourSeat ?? 0;
    final align = seatAlignment(s.seat, your, room.maxSeats);
    // 上方座位：气泡开在下方；其余开在上方
    final openBelow = align.y < -0.2;

    const emojis = {
      'egg': '🥚',
      'tomato': '🍅',
      'flower': '🌸',
      'clap': '👏',
      'beer': '🍺',
      'brick': '🧱',
    };

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _propMenuSeat = null),
            child: const ColoredBox(color: Color(0x22000000)),
          ),
        ),
        Align(
          alignment: align,
          child: Transform.translate(
            offset: Offset(0, openBelow ? 56 : -58),
            child: Material(
              color: const Color(0xF512221A),
              elevation: 8,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 168,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x8CC9A227)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _displayName(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.notoSansSc(
                        color: const Color(0xFFC9A227),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in propOptions)
                          SizedBox(
                            width: 46,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                Sfx.instance.click();
                                widget.client.throwProp(s.seat, p.$1);
                                setState(() => _propMenuSeat = null);
                              },
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1A2E24),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: const Color(0x47C9A227)),
                                ),
                                child: Column(
                                  children: [
                                    Text(emojis[p.$1] ?? '✨',
                                        style: const TextStyle(fontSize: 18)),
                                    const SizedBox(height: 2),
                                    Text(
                                      p.$2,
                                      style: GoogleFonts.notoSansSc(
                                        color: const Color(0xFFE8D5A3),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.client.room;
    if (room == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final myTurn = room.legalActions != null &&
        room.yourSeat != null &&
        room.currentSeat == room.yourSeat;
    final your = room.yourSeat ?? 0;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0E2A1C), Color(0xFF061410)],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _topBar(room),
                  if (myTurn)
                    Container(
                      width: double.infinity,
                      color: const Color(0x55C9A227),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (room.actionDeadline != null) ...[
                            CountdownRing(
                              progress: _countdownProgress,
                              secondsLeft: _secondsLeft,
                              size: 36,
                            ),
                            const SizedBox(width: 10),
                          ],
                          Text(
                            '轮到你行动',
                            style: GoogleFonts.notoSansSc(
                              color: const Color(0xFFFFF8E1),
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(child: _table(room)),
                  _micStatusBar(room),
                  if (room.isWaiting || room.isSpectator) _waitingBar(room),
                  if (myTurn && room.legalActions != null)
                    ActionBar(
                      legal: room.legalActions!,
                      pot: room.pot,
                      onAction: (a, {amount}) =>
                          widget.client.action(a, amount: amount),
                    ),
                ],
              ),
              if (_showRank) _rankPanel(room),
              if (_showChat) _chatPopover(),
              Positioned(
                right: 12,
                bottom: 148,
                child: Material(
                  color: VoiceRoom.instance.micOn
                      ? const Color(0xFFC9A227)
                      : const Color(0xEE1A2E24),
                  shape: const CircleBorder(),
                  elevation: 3,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () async {
                      await Sfx.instance.click();
                      try {
                        final on = await VoiceRoom.instance.toggle();
                        if (mounted) {
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(on ? '已开麦' : '已闭麦'),
                            duration: const Duration(seconds: 1),
                          ));
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text('$e')));
                        }
                      }
                    },
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        VoiceRoom.instance.micOn ? Icons.mic : Icons.mic_off,
                        size: 20,
                        color: VoiceRoom.instance.micOn
                            ? Colors.black
                            : const Color(0xFFE8D5A3),
                      ),
                    ),
                  ),
                ),
              ),
              if (_propMenuSeat != null) _propPopover(room),
              if (_flying != null)
                PropFlightOverlay(
                  event: _flying!,
                  from: seatAlignment(_flying!.fromSeat, your, room.maxSeats),
                  to: seatAlignment(_flying!.toSeat, your, room.maxSeats),
                  onDone: () {
                    if (mounted) setState(() => _flying = null);
                  },
                ),
            ],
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

  bool _rebuyBusy = false;

  Future<void> _showPayQrDialog(RoomState room) async {
    if (room.yourSeat == null || room.isSpectator) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('入座后才能补筹')),
      );
      return;
    }
    final chips = _myChips(room);
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2E24),
        title: Text(
          '补筹',
          style: GoogleFonts.notoSansSc(
            color: const Color(0xFFC9A227),
            fontWeight: FontWeight.w700,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '随时可补 · 每次 +100 筹码',
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansSc(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                chips >= 0 ? '当前筹码 $chips' : '当前筹码 —',
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansSc(
                  color: const Color(0xFFE8D5A3),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                chips == 0 && room.yourRebuyCount >= room.maxRebuys
                    ? '补筹次数已满，确认后将强制开新一局'
                    : '本会话补筹 ${room.yourRebuyCount}/${room.maxRebuys} 次',
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansSc(
                  color: const Color(0xFF9BB59A),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '扫码支付（展示收款码，无真实支付校验）',
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansSc(
                  color: const Color(0xFF90A4AE),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/images/pay_qr.jpg',
                  fit: BoxFit.contain,
                  width: 168,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('关闭',
                style: GoogleFonts.notoSansSc(color: Colors.white70)),
          ),
          TextButton(
            onPressed: _rebuyBusy ||
                    (room.yourRebuyCount >= room.maxRebuys && chips > 0)
                ? null
                : () {
                    Navigator.pop(ctx);
                    _claimRebuy(
                      forceNewGame: chips == 0 &&
                          room.yourRebuyCount >= room.maxRebuys,
                    );
                  },
            child: Text(
              chips == 0 && room.yourRebuyCount >= room.maxRebuys
                  ? '开新一局（补筹已满）'
                  : room.yourRebuyCount >= room.maxRebuys
                      ? '已达上限'
                      : '确认补筹 +100',
              style: GoogleFonts.notoSansSc(
                color: const Color(0xFFC9A227),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _claimRebuy({bool forceNewGame = false}) {
    if (_rebuyBusy) return;
    _rebuyBusy = true;
    Sfx.instance.click();
    widget.client.claimBrokeBonus();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            forceNewGame ? '补筹已满，正在开新一局…' : '已申请补筹 +100',
          ),
          duration: const Duration(milliseconds: 1200),
        ),
      );
    }
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      _rebuyBusy = false;
    });
  }

  Widget _topBar(RoomState room) {
    final offline = !widget.client.connected;
    final canRebuy = room.yourSeat != null && !room.isSpectator;
    final myChips = _myChips(room);
    final maxedBroke = canRebuy &&
        myChips == 0 &&
        room.yourRebuyCount >= room.maxRebuys;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            onPressed: _leaving
                ? null
                : () {
                    Sfx.instance.click();
                    widget.client.leaveRoom();
                    _goLobby();
                  },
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
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('房间号已复制，大厅加入即可回座')),
                    );
                  },
                  child: Text(
                    offline
                        ? '房间 ${room.roomCode} ·已断线'
                        : '房间 ${room.roomCode}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansSc(
                      color: offline
                          ? const Color(0xFFEF9A9A)
                          : const Color(0xFFC9A227),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  '${_phaseLabel(room.phase)} · ${room.smallBlind}/${room.bigBlind} · 加注≤${room.settings.maxRaise}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.notoSansSc(
                      color: const Color(0xFF9BB59A), fontSize: 11),
                ),
              ],
            ),
          ),
          // 固定占位：始终渲染，仅改可用性，避免顶栏左右跳动
          IconButton(
            tooltip: !canRebuy
                ? '入座后可补筹'
                : maxedBroke
                    ? '已满，将开新一局'
                    : room.yourRebuyCount >= room.maxRebuys
                        ? '补筹已满 ${room.yourRebuyCount}/${room.maxRebuys}'
                        : '补筹 +100（${room.yourRebuyCount}/${room.maxRebuys}）',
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
              color: canRebuy
                  ? const Color(0xFFFFD54F)
                  : const Color(0x66E8D5A3),
            ),
          ),
          IconButton(
            tooltip: '玩法规则',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
            onPressed: () {
              Sfx.instance.click();
              _showRulesDialog();
            },
            icon: const Icon(Icons.menu_book_outlined, color: Color(0xFFE8D5A3)),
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
      final canSit =
          room.isWaiting && room.seats.length < room.maxSeats;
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
              style: GoogleFonts.notoSansSc(color: const Color(0xFFE8D5A3)),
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
                  style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w700),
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
              style: GoogleFonts.notoSansSc(color: const Color(0xFFE8D5A3)),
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
                  style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w700),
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
                ? '核对牌面后请点准备（$readyCount/$needReady）'
                : (_isHost ? '可添加机器人，凑齐后开始（最多6人）' : '等待房主开始…'),
            style: GoogleFonts.notoSansSc(color: const Color(0xFFE8D5A3)),
          ),
          if (betweenHands) ...[
            const SizedBox(height: 8),
            Text(
              '所有有筹码的玩家准备后自动开下一局',
              style: GoogleFonts.notoSansSc(
                color: const Color(0xFF9BB59A),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: room.youReady
                    ? null
                    : () {
                        Sfx.instance.click();
                        widget.client.ready();
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFC9A227),
                  foregroundColor: const Color(0xFF1A1200),
                  disabledBackgroundColor: const Color(0xFF556B2F),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(
                  room.youReady ? '已准备，等待其他人…' : '准备（可以开下一局）',
                  style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w700),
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

  Widget _table(RoomState room) {
    final max = room.maxSeats;
    final your = room.yourSeat ?? 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            Center(
              child: Container(
                width: constraints.maxWidth * 0.86,
                height: constraints.maxHeight * 0.55,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(constraints.maxWidth),
                  gradient: const RadialGradient(
                    colors: [Color(0xFF1F6B45), Color(0xFF0F3D28)],
                  ),
                  border: Border.all(color: const Color(0xFF8B6914), width: 6),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '底池 ${room.pot}',
                      style: GoogleFonts.libreBaskerville(
                        color: const Color(0xFFFFE082),
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < 5; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          PlayingCardWidget(
                            card: i < room.communityCards.length
                                ? room.communityCards[i]
                                : null,
                            faceDown: i >= room.communityCards.length,
                            width: 40,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            for (final s in room.seats)
              Align(
                alignment: seatAlignment(s.seat, your, max),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_bubbles[s.seat] != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        constraints: const BoxConstraints(maxWidth: 140),
                        decoration: BoxDecoration(
                          color: const Color(0xF0FFFDE7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFFC107)),
                        ),
                        child: Text(
                          _bubbles[s.seat]!,
                          style: GoogleFonts.notoSansSc(
                            color: Colors.black87,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (room.currentSeat == s.seat &&
                        room.actionDeadline != null &&
                        s.seat != room.yourSeat)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: CountdownRing(
                          progress: _countdownProgress,
                          secondsLeft: _secondsLeft,
                          size: 32,
                        ),
                      ),
                    _seatChip(s, room),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _micStatusBar(RoomState room) {
    final humans = room.seats.where((s) => !s.isBot).toList();
    if (humans.isEmpty) return const SizedBox.shrink();
    final onNames = <String>[];
    final offNames = <String>[];
    for (final s in humans) {
      final on = s.seat == room.yourSeat
          ? VoiceRoom.instance.micOn
          : (widget.client.micOnSeats.contains(s.seat) || s.micOn);
      if (on) {
        onNames.add(s.name);
      } else {
        offNames.add(s.name);
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: const Color(0xCC0A1A12),
      child: Text(
        '开麦：${onNames.isEmpty ? '无' : onNames.join('、')}　闭麦：${offNames.isEmpty ? '无' : offNames.join('、')}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.notoSansSc(
          color: const Color(0xFFE8D5A3),
          fontSize: 11,
          height: 1.35,
        ),
      ),
    );
  }

  Widget _seatChip(SeatModel s, RoomState room) {
    final active = room.currentSeat == s.seat;
    final isYou = s.seat == room.yourSeat;
    final cards = s.holeCards;
    return GestureDetector(
      onLongPress: _isHost && s.isBot && room.isWaiting
          ? () async {
              await Sfx.instance.click();
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: const Color(0xFF1A2E24),
                  title: Text('移除机器人',
                      style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227))),
                  content: Text('确定移除 ${_displayName(s)}？',
                      style: GoogleFonts.notoSansSc(color: Colors.white70)),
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
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: s.folded ? const Color(0x99222222) : const Color(0xE6182A20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active
                ? const Color(0xFFFFD54F)
                : isYou
                    ? const Color(0xFFC9A227)
                    : const Color(0x55445544),
            width: active ? 2.4 : 1.1,
          ),
          boxShadow: active
              ? const [
                  BoxShadow(
                    color: Color(0x66FFD54F),
                    blurRadius: 12,
                    spreadRadius: 1,
                  )
                ]
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerAvatar(
                  avatarId: s.avatarId,
                  avatarUrl: s.avatarUrl,
                  localPath: isYou ? widget.client.localAvatarPath : null,
                  size: 34,
                  offline: !s.connected,
                  micOn: s.isBot
                      ? null
                      : (isYou
                          ? VoiceRoom.instance.micOn
                          : widget.client.micOnSeats.contains(s.seat) ||
                              s.micOn),
                  onTap: () => _onAvatarTap(s),
                ),
                const SizedBox(width: 4),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (s.isDealer) _badge('D', const Color(0xFFC9A227)),
                        if (s.isSmallBlind) _badge('SB', const Color(0xFF90CAF9)),
                        if (s.isBigBlind) _badge('BB', const Color(0xFFEF9A9A)),
                        Text(
                          _displayName(s),
                          style: GoogleFonts.notoSansSc(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '${s.chips}${!s.connected ? ' ·断线' : ''}${room.awaitingReady && room.isSeatReady(s.seat) ? ' ·已准备' : ''}${!s.isBot ? ((isYou ? VoiceRoom.instance.micOn : (widget.client.micOnSeats.contains(s.seat) || s.micOn)) ? ' ·开麦' : ' ·闭麦') : ''}',
                      style: GoogleFonts.notoSansSc(
                        color: room.awaitingReady && room.isSeatReady(s.seat)
                            ? const Color(0xFF81C784)
                            : const Color(0xFFB8C9B0),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (s.bet > 0)
              Text('下注 ${s.bet}',
                  style: GoogleFonts.notoSansSc(
                      color: const Color(0xFFFFE082), fontSize: 10)),
            if (s.lastAction != null)
              Text(_actionLabel(s.lastAction!),
                  style: GoogleFonts.notoSansSc(
                      color: const Color(0xFF9E9E9E), fontSize: 9)),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayingCardWidget(
                  card: cards != null && cards.isNotEmpty ? cards[0] : null,
                  faceDown: cards == null || cards.isEmpty,
                  width: 30,
                ),
                const SizedBox(width: 3),
                PlayingCardWidget(
                  card: cards != null && cards.length > 1 ? cards[1] : null,
                  faceDown: cards == null || cards.length < 2,
                  width: 30,
                ),
              ],
            ),
          ],
        ),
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
      left: 12,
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('生涯积分榜（离开不清除）',
                  style: GoogleFonts.notoSansSc(
                      color: const Color(0xFFC9A227),
                      fontWeight: FontWeight.w700,
                      fontSize: 13)),
              const SizedBox(height: 4),
              Text('净分=兑现+当前筹码-买入',
                  style: GoogleFonts.notoSansSc(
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
                            style: GoogleFonts.notoSansSc(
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
                          style: GoogleFonts.notoSansSc(
                              color: Colors.white, fontSize: 12),
                        ),
                      ),
                      Text(
                        '${list[i].net >= 0 ? '+' : ''}${list[i].net}',
                        style: GoogleFonts.notoSansSc(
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
        ),
      ),
    );
  }

  Widget _chatPopover() {
    final msgs = widget.client.liveChat;
    final recent = msgs.length > 12 ? msgs.sublist(msgs.length - 12) : msgs;
    return Positioned(
      top: 56,
      right: 10,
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
                      style: GoogleFonts.notoSansSc(
                        color: const Color(0xFFC9A227),
                        fontWeight: FontWeight.w700,
                      )),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _showChat = false),
                    icon: const Icon(Icons.close, size: 18, color: Colors.white54),
                  ),
                ],
              ),
              SizedBox(
                height: 120,
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final t in kQuickChats)
                        ActionChip(
                          label: Text(
                            t,
                            style: GoogleFonts.notoSansSc(
                              fontSize: 11,
                              color: const Color(0xFFE8D5A3),
                            ),
                          ),
                          backgroundColor: const Color(0x33202820),
                          side: const BorderSide(color: Color(0x44C9A227)),
                          onPressed: () => _sendChatText(t, closeAfter: true),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 110,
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
                        style: GoogleFonts.notoSansSc(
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
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      maxLength: 60,
                      decoration: InputDecoration(
                        hintText: '自定义一句…',
                        hintStyle: const TextStyle(color: Color(0x66FFFFFF)),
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
    );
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
            for (final n in options)
              ListTile(
                title: Text(n,
                    style: GoogleFonts.notoSansSc(color: Colors.white)),
                onTap: () => Navigator.pop(ctx, n),
              ),
            ListTile(
              title: Text('随机一个',
                  style: GoogleFonts.notoSansSc(color: const Color(0xFFE8D5A3))),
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
