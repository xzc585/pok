import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio/sfx.dart';
import '../chat/bot_names.dart';
import '../models/game_models.dart';
import '../net/ws_client.dart';
import 'player_avatar.dart';
import 'prop_icon.dart';

const _gold = Color(0xFFFFDB8C);
const _mint = Color(0xFF93E8BD);
const _cream = Color(0xFFFFF5DA);
const _muted = Color(0xFFA8C6B9);
const _peach = Color(0xFFFFAE93);

// Store choices only for the lifetime of this client. Never remember a target.
final _history = Expando<_Choices>();

class _Choices {
  final _counts = <String, int>{};
  String? latest;

  void record(String prop) {
    latest = prop;
    _counts[prop] = (_counts[prop] ?? 0) + 1;
  }

  String? get frequent {
    String? best;
    var uses = 1;
    for (final entry in _counts.entries) {
      if (entry.key != latest && entry.value > uses) {
        uses = entry.value;
        best = entry.key;
      }
    }
    return best;
  }
}

/// Fits inside the felt's Stack, leaving the action bar and turn clock accessible.
class PlayerInteractionSheet extends StatefulWidget {
  const PlayerInteractionSheet({
    super.key,
    required this.client,
    required this.target,
    required this.onClose,
  });

  final PokClient client;
  final SeatModel target;
  final VoidCallback onClose;

  @override
  State<PlayerInteractionSheet> createState() => _PlayerInteractionSheetState();
}

class _PlayerInteractionSheetState extends State<PlayerInteractionSheet> {
  late final _roomCode = widget.client.room?.roomCode;
  bool _closed = false;
  bool _chat = false;

  SeatModel? _target() {
    final room = widget.client.room;
    if (!widget.client.connected ||
        !widget.client.roomReady ||
        room == null ||
        room.roomCode != _roomCode ||
        room.isSpectator ||
        room.yourSeat == null ||
        !room.seats.any((s) => s.seat == room.yourSeat && s.connected) ||
        room.yourSeat == widget.target.seat) {
      return null;
    }
    return room.seats
        .where((s) =>
            s.seat == widget.target.seat &&
            s.id == widget.target.id &&
            s.name == widget.target.name)
        .firstOrNull;
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    widget.onClose();
  }

  void _send(ValueChanged<SeatModel> submit) {
    if (_closed) return;
    // A fresh snapshot can arrive between pointer down and pointer up.
    final player = _target();
    if (player != null && player.connected) {
      submit(player);
      unawaited(HapticFeedback.lightImpact());
      unawaited(Sfx.instance.click());
    }
    _close();
  }

  void _prop(String prop) => _send((player) {
        widget.client.throwProp(player.seat, prop);
        (_history[widget.client] ??= _Choices()).record(prop);
      });

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      ModalBarrier(
        color: const Color(0x8A020E0B),
        onDismiss: _close,
        semanticsLabel: '关闭互动面板',
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 372),
            child: Material(
              color: const Color(0xFF102A22),
              elevation: 14,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xAAE6BC68)),
              ),
              child: Ink(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF194435), Color(0xFF0C211B)],
                  ),
                ),
                child: ListenableBuilder(
                  listenable: widget.client,
                  builder: (_, __) {
                    final player = _target();
                    if (player == null) {
                      return Row(children: [
                        const Expanded(
                            child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('当前无法互动，请重新选择玩家',
                              style: TextStyle(color: _cream)),
                        )),
                        _closeButton(),
                      ]);
                    }
                    final room = widget.client.room!;
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        _profile(room, player),
                        const SizedBox(height: 8),
                        _stats(room, player),
                        if (player.connected) ...[
                          _tabs(_history[widget.client]),
                          if (_chat)
                            _shouts(player)
                          else ...[
                            _group(
                                '喝彩', _mint, const ['clap', 'flower', 'beer']),
                            const SizedBox(height: 7),
                            _group(
                                '逗趣', _peach, const ['tomato', 'egg', 'brick']),
                          ],
                        ] else
                          const Padding(
                            padding: EdgeInsets.only(top: 14),
                            child: Text('玩家已离线，回座后可互动',
                                style: TextStyle(color: _muted, fontSize: 13)),
                          ),
                      ]),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _closeButton() => IconButton(
        tooltip: '关闭',
        onPressed: _close,
        icon: const Icon(Icons.close_rounded, color: _muted, size: 21),
      );

  Widget _profile(RoomState room, SeatModel player) {
    final status = switch (player) {
      _ when !player.connected => '已离线',
      _ when player.folded => '已弃牌',
      _ when player.allIn => '已全下',
      _ when room.currentSeat == player.seat => '行动中',
      _ when room.isSeatReady(player.seat) => '已准备',
      _ => '在线',
    };
    final subtitle = [
      '${player.seat + 1} 号座',
      if (room.hostId == player.id) '房主',
      if (player.isBot) kBotStyles[player.name]?.split(' · ').first ?? '机器人',
      status,
    ].join(' · ');
    return Row(children: [
      PlayerAvatar(
        avatarId: player.avatarId,
        avatarUrl: player.avatarUrl,
        size: 44,
        offline: !player.connected,
        micOn: player.isBot
            ? null
            : widget.client.micOnSeats.contains(player.seat),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(player.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: _cream, fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(subtitle,
                  style: TextStyle(
                      color: player.connected ? _mint : _peach,
                      fontSize: 12,
                      fontWeight: FontWeight.w600))),
        ]),
      ),
      _closeButton(),
    ]);
  }

  Widget _stats(RoomState room, SeatModel player) {
    final net = room.ranking
        .where(
            (r) => r.seated && r.seat == player.seat && r.name == player.name)
        .firstOrNull
        ?.net;
    Widget item(String title, String value, Color color) => Expanded(
          child: Column(children: [
            FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value,
                    style: TextStyle(
                        color: color,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()]))),
            FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(title,
                    style: const TextStyle(color: _muted, fontSize: 11))),
          ]),
        );
    final line =
        Container(width: 1, height: 22, color: const Color(0x2BE2C88F));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
          color: const Color(0x4F071810),
          borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        item('剩余筹码', '${player.chips}', _gold),
        line,
        item('本轮投入', '${player.bet}', _cream),
        line,
        item(
            '本桌净分',
            net == null ? '—' : '${net > 0 ? '+' : ''}$net',
            net == null || net == 0
                ? _cream
                : net > 0
                    ? _mint
                    : _peach),
      ]),
    );
  }

  Widget _tabs(_Choices? choices) {
    final recent = choices?.latest;
    final frequent = choices?.frequent;
    Widget tab(String text, bool chat) {
      final selected = chat == _chat;
      return Semantics(
        selected: selected,
        child: TextButton(
          onPressed: () {
            if (selected) return;
            unawaited(HapticFeedback.selectionClick());
            setState(() => _chat = chat);
          },
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(52, 44),
            foregroundColor: selected ? _gold : _muted,
          ),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text,
                  style: TextStyle(
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                      decoration: selected ? TextDecoration.underline : null,
                      decorationColor: _gold))),
        ),
      );
    }

    return Row(children: [
      SizedBox(width: 52, child: tab('道具', false)),
      SizedBox(width: 52, child: tab('喊话', true)),
      if (_chat || recent == null)
        Expanded(
            child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(_chat ? '全桌可见' : '点按即送',
                        style: TextStyle(
                            color: _chat ? _gold : _muted, fontSize: 12)))))
      else ...[
        if (frequent != null)
          Expanded(child: _tile(frequent, _gold, quick: '常用')),
        Expanded(child: _tile(recent, _gold, quick: '最近')),
      ],
    ]);
  }

  Widget _shouts(SeatModel player) {
    Widget phrase(String text) => Expanded(
          child: FilledButton.tonal(
            onPressed: () =>
                _send((s) => widget.client.chat('@${s.name} $text')),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF22533F),
              foregroundColor: _cream,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 44),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0x477AC9A0))),
            ),
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(text,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600))),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text('@${player.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _mint, fontSize: 13)),
      const SizedBox(height: 4),
      Row(children: [phrase('好牌'), const SizedBox(width: 8), phrase('打得漂亮')]),
      Row(children: [phrase('请多指教'), const SizedBox(width: 8), phrase('下一手见')]),
    ]);
  }

  Widget _group(String name, Color color, List<String> props) {
    return Row(children: [
      SizedBox(
          width: 30,
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(name,
                  style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)))),
      for (final prop in props)
        Expanded(
            child: Padding(
                padding: const EdgeInsets.only(left: 7),
                child: _tile(prop, color))),
    ]);
  }

  Widget _tile(String prop, Color color, {String? quick}) {
    final name = propOptions.firstWhere((entry) => entry.$1 == prop).$2;
    final icon = PropIcon(prop, size: quick == null ? 29 : 22);
    final label = Text(quick ?? name,
        style: TextStyle(
            color: quick == null ? _cream : _gold,
            fontSize: 12,
            height: 1.2,
            fontWeight: FontWeight.w600));
    return Semantics(
      button: true,
      label: '${quick ?? ''}送出$name',
      onTap: () => _prop(prop),
      excludeSemantics: true,
      child: Material(
        color:
            quick == null ? color.withValues(alpha: .09) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: quick == null
              ? BorderSide(color: color.withValues(alpha: .22))
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _prop(prop),
          splashColor: color.withValues(alpha: .3),
          child: SizedBox(
              height: quick == null ? 56 : 44,
              child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: quick == null
                          ? Column(mainAxisSize: MainAxisSize.min, children: [
                              icon,
                              const SizedBox(height: 3),
                              label
                            ])
                          : Row(mainAxisSize: MainAxisSize.min, children: [
                              icon,
                              const SizedBox(width: 4),
                              label
                            ])))),
        ),
      ),
    );
  }
}
