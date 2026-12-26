import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/game_models.dart';
import '../models/standings.dart';
import '../net/ws_client.dart';
import 'connection_control.dart';
import 'player_avatar.dart';

const _gold = Color(0xFFFFD888);
const _ivory = Color(0xFFFFF6DB);
const _mint = Color(0xFF90E9B5);
const _muted = Color(0xFFA6C5B6);
const _red = Color(0xFFFFAA93);

Color _scoreColor(int score) => score > 0
    ? _mint
    : score < 0
        ? _red
        : _ivory;

/// Lives in the table's stack, so a turn change, disconnection or a session
/// vote can update it without leaving an orphaned dialog on the navigator.
class StandingsSheet extends StatefulWidget {
  const StandingsSheet(
      {super.key,
      required this.room,
      required this.client,
      this.lastResult,
      required this.onClose,
      required this.onHistory,
      required this.onRebuy,
      required this.hasHistory,
      required this.rebuyBusy});
  final RoomState room;
  final HandResult? lastResult;
  final PokClient client;
  final VoidCallback onClose, onHistory, onRebuy;
  final bool hasHistory, rebuyBusy;
  @override
  State<StandingsSheet> createState() => _StandingsSheetState();
}

class _StandingsSheetState extends State<StandingsSheet> {
  final _scroll = ScrollController();
  bool _humanOnly = false;
  bool _explaining = false;
  String? _expanded;
  String? _feedback;
  Timer? _message;
  String? _sent;
  Timer? _voteTimer;
  late Standings _board;
  String? _id;
  void _refresh() {
    _id = widget.client.playerId;
    _board = Standings.fromRoom(widget.room, playerId: _id);
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(StandingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room != widget.room || _id != widget.client.playerId) {
      _refresh();
    }
    if (!widget.client.roomReady || widget.room.yourSessionChoice == _sent) {
      _sent = null;
      _voteTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _voteTimer?.cancel();
    _message?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _select(bool only) {
    if (_humanOnly == only) return;
    setState(() {
      _humanOnly = only;
      _expanded = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _copy() async {
    String message;
    try {
      await Clipboard.setData(
          ClipboardData(text: _board.shareText(playersOnly: _humanOnly)));
      message = '战绩已复制';
    } catch (_) {
      message = '复制失败，请重试';
    }
    if (!mounted) return;
    setState(() => _feedback = message);
    _message?.cancel();
    _message = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  void _choose(String choice) {
    final r = widget.client.room;
    if (_sent != null ||
        !widget.client.roomReady ||
        r == null ||
        !identical(r, widget.room) ||
        !r.sessionEnded ||
        r.isSpectator ||
        r.yourSeat == null ||
        r.yourSessionChoice == choice) {
      return;
    }
    setState(() => _sent = choice);
    _voteTimer?.cancel();
    _voteTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _sent = null);
    });
    widget.client.sessionChoice(choice);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.room;
    final rows = _humanOnly ? _board.players : _board.rows;
    final vote = r.sessionEnded;
    final canVote =
        vote && widget.client.roomReady && !r.isSpectator && r.yourSeat != null;
    final me = r.seats.where((s) => s.seat == r.yourSeat).firstOrNull;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Stack(fit: StackFit.expand, children: [
      ModalBarrier(
          color: const Color(0x9F030C09),
          dismissible: true,
          semanticsLabel: '收起积分榜',
          onDismiss: widget.onClose),
      Align(
          alignment: Alignment.bottomCenter,
          child: LayoutBuilder(builder: (context, box) {
            final short = box.maxHeight < 480;
            final height = (box.maxHeight - (short ? 8 : 36)).clamp(0.0, 740.0);
            final footer = canVote ? _voteActions(me) : null;
            final pinned = box.maxHeight >= 420 &&
                MediaQuery.textScalerOf(context).scale(14) < 22;
            return TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: Duration(milliseconds: reduced ? 0 : 210),
                curve: Curves.easeOutCubic,
                builder: (_, value, child) => Transform.translate(
                    offset: Offset(0, 24 * (1 - value)),
                    child: Opacity(opacity: value, child: child)),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 510),
                  height: height,
                  width: double.infinity,
                  decoration: const BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF194737),
                            Color(0xFF0B241E),
                            Color(0xFF081E1A)
                          ],
                          stops: [
                            0,
                            .42,
                            1
                          ]),
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(24)),
                      border:
                          Border(top: BorderSide(color: Color(0x88F8CF78)))),
                  child: Material(
                      color: Colors.transparent,
                      child: Column(children: [
                        _header(rows.isNotEmpty),
                        Expanded(
                            child: Scrollbar(
                                controller: _scroll,
                                child: CustomScrollView(
                                    controller: _scroll,
                                    slivers: [
                                      SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 14),
                                          sliver: SliverList.list(children: [
                                            if (!widget.client.roomReady)
                                              Row(children: [
                                                const Expanded(
                                                    child: Text('已断线 · 上次同步的积分',
                                                        style: TextStyle(
                                                            color: _red,
                                                            fontSize: 12))),
                                                ConnectionControl(
                                                    client: widget.client,
                                                    inRoom: true)
                                              ]),
                                            if (vote) _votingStatus(),
                                            if (footer != null && !pinned)
                                              footer,
                                            if (!vote && _board.rows.isNotEmpty)
                                              _summary(),
                                            if (_board.unsettled)
                                              const Padding(
                                                  padding:
                                                      EdgeInsets.only(top: 8),
                                                  child: Text(
                                                      Standings.pendingNote,
                                                      style: TextStyle(
                                                          color: _muted,
                                                          fontSize: 12))),
                                            _filters(),
                                            if (_explaining)
                                              const Padding(
                                                  padding: EdgeInsets.only(
                                                      bottom: 12),
                                                  child: Text(Standings.rules,
                                                      style: TextStyle(
                                                          color: _ivory,
                                                          fontSize: 13,
                                                          height: 1.55))),
                                            if (_humanOnly)
                                              const Padding(
                                                  padding: EdgeInsets.only(
                                                      bottom: 8),
                                                  child: Text('仅显示真人，保留总榜名次',
                                                      style: TextStyle(
                                                          color: _muted,
                                                          fontSize: 12))),
                                            if (rows.isNotEmpty)
                                              const Padding(
                                                  padding: EdgeInsets.fromLTRB(
                                                      8, 2, 29, 7),
                                                  child: Row(children: [
                                                    Expanded(
                                                        child: Text(
                                                            '总排名  /  玩家',
                                                            style: TextStyle(
                                                                color: _muted,
                                                                fontSize: 12))),
                                                    Text('累计净分',
                                                        style: TextStyle(
                                                            color: _muted,
                                                            fontSize: 12))
                                                  ])),
                                          ])),
                                      if (rows.isEmpty)
                                        SliverToBoxAdapter(
                                            child: Padding(
                                                padding:
                                                    const EdgeInsets.all(24),
                                                child: Center(
                                                    child: Text(
                                                        _board.rows.isEmpty
                                                            ? '暂无积分记录'
                                                            : '暂无真人记录',
                                                        style: const TextStyle(
                                                            color: _muted)))))
                                      else
                                        SliverPadding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12),
                                            sliver: SliverList.builder(
                                                itemCount: rows.length,
                                                itemBuilder: (context, index) =>
                                                    _row(rows[index]))),
                                      if (widget.hasHistory)
                                        SliverToBoxAdapter(
                                            child: Center(
                                                child: TextButton.icon(
                                                    onPressed: widget.onHistory,
                                                    icon: const Icon(
                                                        Icons.history_rounded,
                                                        size: 19),
                                                    label: const Text('查看牌局回顾'),
                                                    style: TextButton.styleFrom(
                                                        foregroundColor:
                                                            _gold)))),
                                      const SliverToBoxAdapter(
                                          child: SizedBox(height: 15))
                                    ]))),
                        if (footer != null && pinned) footer,
                      ])),
                ));
          }))
    ]);
  }

  Widget _header(bool canCopy) {
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 6, 4),
        child: Row(children: [
          const Icon(Icons.emoji_events_rounded, color: _gold, size: 24),
          const SizedBox(width: 7),
          Expanded(
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                          _feedback ??
                              (widget.room.sessionEnded ? '本局结束' : '本桌积分榜'),
                          style: const TextStyle(
                              color: _ivory,
                              fontSize: 20,
                              fontWeight: FontWeight.w800))))),
          IconButton(
              tooltip: '复制战绩',
              onPressed: canCopy && widget.client.roomReady ? _copy : null,
              icon: const Icon(Icons.copy_rounded, size: 20),
              color: _gold),
          IconButton(
              tooltip: '关闭积分榜',
              onPressed: widget.onClose,
              icon: const Icon(Icons.close_rounded),
              color: _muted),
        ]));
  }

  Widget _summary() {
    final me = _board.me;
    final room = widget.room;
    final seated = _board.rows.where((s) => s.entry.seated);
    Widget stat(String label, String value, Color color) => Expanded(
            child: Column(children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted, fontSize: 12)),
          const SizedBox(height: 4),
          FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w800,
                      fontSize: 22,
                      fontFeatures: const [FontFeature.tabularFigures()]))),
        ]));
    return Container(
        decoration: BoxDecoration(
            color: const Color(0x68102B21),
            border: Border.all(color: const Color(0x3CFAD581)),
            borderRadius: BorderRadius.circular(16)),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
        child: Row(
            children: me != null
                ? [
                    stat(me.tied ? '我的排名 · 并列' : '我的排名', '第 ${me.rank} 名',
                        _gold),
                    stat('我的净分', me.netText, _scoreColor(me.entry.net)),
                    stat('剩余筹码', '${me.entry.chips}', _ivory),
                  ]
                : [
                    stat('在座', '${seated.length} / ${room.maxSeats}', _gold),
                    stat(
                        '真人在座',
                        '${seated.where((s) => !s.entry.isBot).length}',
                        _ivory),
                    stat('观战', '${room.spectatorCount}', _ivory),
                  ]));
  }

  Widget _filters() {
    Widget tab(bool only, String text) => Expanded(
        child: TextButton(
            style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                foregroundColor: _humanOnly == only ? _gold : _muted,
                backgroundColor:
                    _humanOnly == only ? const Color(0x2AF4C666) : null,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12))),
            onPressed: () => _select(only),
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(text,
                    style: const TextStyle(fontWeight: FontWeight.w700)))));
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          tab(false, '全部 ${_board.rows.length}'),
          const SizedBox(width: 4),
          tab(true, '真人 ${_board.players.length}'),
          const SizedBox(width: 6),
          TextButton(
              onPressed: () => setState(() => _explaining = !_explaining),
              style: TextButton.styleFrom(foregroundColor: _mint),
              child: Text(_explaining ? '收起说明' : '计分说明',
                  style: const TextStyle(fontSize: 13))),
        ]));
  }

  Widget _row(StandingRow item) {
    final r = item.entry;
    final open = _expanded == r.name;
    final vs = widget.room.seats
        .where((s) => r.seated && s.seat == r.seat && s.name == r.name)
        .firstOrNull;
    final status = [
      if (item.mine) '我',
      if (r.isBot && item.status != '机器人') '机器人',
      item.status,
      if (r.seated) '筹码 ${r.chips}'
    ].join(' · ');
    final medal = switch (item.rank) {
      1 => _gold,
      2 => const Color(0xFFD8E5EE),
      3 => const Color(0xFFFFB78A),
      _ => _muted
    };
    final highlight = item.mine || open;
    Widget num(String label, String value) => Expanded(
            child: Column(children: [
          FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  style: const TextStyle(fontSize: 12, color: _muted))),
          const SizedBox(height: 4),
          FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _ivory,
                      fontSize: 15)))
        ]));
    return Padding(
        key: ValueKey('standing-${r.name}'),
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
            color:
                highlight ? const Color(0xFF214939) : const Color(0x6B12372D),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(
                    color: item.mine
                        ? const Color(0xAACFB269)
                        : const Color(0x153FC28C))),
            child: InkWell(
                onTap: () => setState(() => _expanded = open ? null : r.name),
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(6, 10, 8, 10),
                    child: Column(children: [
                      Row(children: [
                        SizedBox(
                            width: 32,
                            child: Column(children: [
                              Container(
                                  width: 26,
                                  height: 26,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                      color: medal.withValues(
                                          alpha: item.rank <= 3 ? 0.17 : 0),
                                      shape: BoxShape.circle),
                                  child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('${item.rank}',
                                          style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                              color: medal)))),
                              if (item.tied)
                                const Text('并列',
                                    style:
                                        TextStyle(fontSize: 10, color: _muted))
                            ])),
                        const SizedBox(width: 5),
                        PlayerAvatar(
                            avatarId: r.avatarId,
                            avatarUrl: vs?.avatarUrl,
                            localPath: item.mine
                                ? widget.client.localAvatarPath
                                : null,
                            size: 32,
                            offline: !r.connected),
                        const SizedBox(width: 9),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(r.name,
                                  maxLines: open ? 3 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: item.mine ? _gold : Colors.white,
                                      fontSize: 15)),
                              const SizedBox(height: 2),
                              Text(status,
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: item.mine ? _mint : _muted),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis)
                            ])),
                        const SizedBox(width: 5),
                        SizedBox(
                            width: 70,
                            child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(item.netText,
                                    style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.bold,
                                        color: _scoreColor(r.net),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ])))),
                        const SizedBox(width: 3),
                        Icon(open ? Icons.expand_less : Icons.expand_more,
                            color: _muted, size: 17),
                      ]),
                      AnimatedSize(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          child: open
                              ? Column(children: [
                                  const Divider(
                                      color: Color(0x3351AB8B), height: 22),
                                  Row(children: [
                                    num('累计带入', '${r.totalBuyIn}'),
                                    num('已带走', item.cashOut?.toString() ?? '—'),
                                    num('本局补筹', '${r.rebuyCount} 次')
                                  ]),
                                  const SizedBox(height: 5)
                                ])
                              : const SizedBox(width: double.infinity)),
                    ])))));
  }

  Widget _votingStatus() {
    final r = widget.room;
    final votes = r.sessionVotes;
    final count = votes.where((v) => v.choice != null).length;
    final by = r.sessionEndedBy;
    final result = widget.lastResult;
    return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: const Color(0x66051D14),
            borderRadius: BorderRadius.circular(15)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              by == null && r.settings.roundHands > 0
                  ? '${r.settings.roundHands} 手打满 · 已选择 $count/${votes.length}'
                  : '${(by == null || by.isEmpty) ? '有玩家' : by} 筹码归零 · 已选择 $count/${votes.length}',
              style:
                  const TextStyle(color: _gold, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (result != null &&
              result.roomCode == r.roomCode &&
              result.winners.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                  '第 ${r.handNumber} 手 · 底池 ${result.pot}　${result.winners.map((w) => "${w.name} 分得 ${w.amount}").join("、")}',
                  style: const TextStyle(color: _ivory, fontSize: 12)),
            ),
          ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                  value: votes.isEmpty ? 0 : count / votes.length,
                  color: _gold,
                  backgroundColor: const Color(0x55416958))),
          const SizedBox(height: 10),
          Wrap(runSpacing: 5, spacing: 5, children: [
            for (final v in votes)
              Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: const Color(0xFF214738)),
                  child: Text('${v.name} · ${v.choiceLabel}',
                      style: TextStyle(
                          color: v.choice == null
                              ? _muted
                              : v.choice == 'continue'
                                  ? _mint
                                  : _gold,
                          fontSize: 12)))
          ]),
          const SizedBox(height: 8),
          Text(
              r.sessionVoteMismatch
                  ? '选择不一致，请改选至全员一致。'
                  : '在座真人需选择一致。45 秒内未选默认继续。',
              style: TextStyle(
                  color: r.sessionVoteMismatch ? _red : _muted, fontSize: 12)),
          const Text('继续保留筹码。开新局恢复初始筹码，累计净分保留。',
              style: TextStyle(color: _muted, fontSize: 12)),
          if (r.settings.blindChange.isNotEmpty)
            Text('继续后${r.settings.blindChange}。',
                style: const TextStyle(color: _mint, fontSize: 12)),
        ]));
  }

  Widget _voteActions(SeatModel? me) {
    final room = widget.room;
    Widget vote(String choice, String title) {
      final selected = room.yourSessionChoice == choice;
      final primary =
          room.yourSessionChoice == null ? choice == 'continue' : selected;
      return Expanded(
          child: FilledButton(
              onPressed:
                  !selected && _sent == null ? () => _choose(choice) : null,
              style: FilledButton.styleFrom(
                  backgroundColor: primary ? _gold : const Color(0xFF275749),
                  foregroundColor: primary ? const Color(0xFF172E25) : _ivory,
                  disabledBackgroundColor:
                      selected ? _mint : const Color(0xFF224235),
                  disabledForegroundColor:
                      selected ? const Color(0xFF0A2B21) : _muted,
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12))),
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (selected) const Icon(Icons.check_rounded, size: 18),
                    Text(_sent == choice ? '提交中…' : title,
                        style: const TextStyle(fontWeight: FontWeight.w700))
                  ]))));
    }

    return Padding(
        padding: const EdgeInsets.fromLTRB(12, 5, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (me?.chips == 0 && room.yourRebuyCount < room.maxRebuys)
            TextButton(
                onPressed: widget.rebuyBusy ? null : widget.onRebuy,
                child: Text('补筹 +${room.rebuyAmount}',
                    style: const TextStyle(color: _gold))),
          Row(children: [
            vote('continue', '准备继续'),
            const SizedBox(width: 10),
            vote('new_game', '开新一局')
          ])
        ]));
  }
}
