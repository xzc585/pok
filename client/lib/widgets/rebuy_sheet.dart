import 'package:flutter/material.dart';
import '../models/game_models.dart';
import '../net/ws_client.dart';

const _gold = Color(0xFFFFD478);
const _muted = Color(0xFFADCCC0);

class RebuySheet extends StatelessWidget {
  const RebuySheet({super.key, required this.client, required this.initial});
  final PokClient client;
  final RoomState initial;

  @override
  Widget build(BuildContext context) {
    final oldSeat =
        initial.seats.where((s) => s.seat == initial.yourSeat).firstOrNull;
    return ListenableBuilder(
        listenable: client,
        builder: (context, _) {
          final room = client.room ?? initial;
          final me =
              room.seats.where((s) => s.seat == room.yourSeat).firstOrNull;
          final online = client.roomReady &&
              room.roomCode == initial.roomCode &&
              !room.isSpectator &&
              me != null &&
              me.id == oldSeat?.id &&
              me.seat == oldSeat?.seat;
          final amount = room.rebuyAmount;
          final chips = me?.chips ?? 0;
          final used = room.yourRebuyCount;
          final limit = room.maxRebuys;
          final full = used >= limit;
          final reset =
              full && chips == 0 && (room.isWaiting || room.sessionEnded);
          final canConfirm = online && (!full || reset);
          return SafeArea(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          const Icon(Icons.toll_rounded, color: _gold),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(reset ? '开新一局' : '补筹',
                                  style: const TextStyle(
                                      color: _gold,
                                      fontSize: 21,
                                      fontWeight: FontWeight.bold))),
                          IconButton(
                              tooltip: '关闭',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close, color: _muted)),
                        ]),
                        const SizedBox(height: 10),
                        if (!full) ...[
                          Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 19),
                              decoration: BoxDecoration(
                                  color: const Color(0xFF153E32),
                                  borderRadius: BorderRadius.circular(18)),
                              child: Row(children: [
                                _balance('当前筹码', chips),
                                Column(children: [
                                  Text('+$amount',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: _gold)),
                                  const Icon(Icons.east_rounded, color: _gold)
                                ]),
                                _balance('补筹后', chips + amount, gold: true)
                              ])),
                          const SizedBox(height: 15),
                          Text(
                              '本桌初始 ${room.settings.startingChips} · 每次补一半${room.settings.startingChips.isOdd ? '（向下取整）' : ''}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 14)),
                        ] else
                          Text(
                              reset
                                  ? '你的筹码和补筹次数已用完。开新局后全桌恢复初始筹码，补筹次数清零，累计净分保留。'
                                  : '本局补筹次数已用完。',
                              style: const TextStyle(
                                  color: Color(0xFFFFBE99), height: 1.5)),
                        const SizedBox(height: 6),
                        Text('已补 $used / $limit 次',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: _muted)),
                        if (!online)
                          const Text('连接或座位已变化，请回到牌桌后重试',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFFFFB09A))),
                        if (!full &&
                            !room.isWaiting &&
                            (me?.folded == true || me?.allIn == true))
                          const Text('补筹不会改变本手弃牌或全下状态',
                              style: TextStyle(color: _muted),
                              textAlign: TextAlign.center),
                        if (!full)
                          Theme(
                              data: Theme.of(context)
                                  .copyWith(dividerColor: Colors.transparent),
                              child: ExpansionTile(
                                  title: const Text('查看收款码',
                                      style: TextStyle(
                                          color: _muted, fontSize: 14)),
                                  tilePadding: EdgeInsets.zero,
                                  children: [
                                    const Text('仅展示收款码，不校验支付',
                                        style: TextStyle(
                                            color: _muted, fontSize: 12)),
                                    const SizedBox(height: 8),
                                    ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.asset(
                                            'assets/images/pay_qr.jpg',
                                            width: 168,
                                            fit: BoxFit.contain)),
                                    const SizedBox(height: 12)
                                  ])),
                        const SizedBox(height: 12),
                        FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor:
                                  reset ? const Color(0xFFFFB49F) : _gold,
                              foregroundColor: const Color(0xFF13251B),
                              minimumSize: const Size.fromHeight(49)),
                          onPressed: canConfirm
                              ? () {
                                  if (ModalRoute.isCurrentOf(context) != true ||
                                      !client.roomReady ||
                                      !identical(client.room, room)) {
                                    return;
                                  }
                                  Navigator.of(context).pop(room);
                                }
                              : null,
                          child: Text(
                              reset
                                  ? '确认全桌开新局'
                                  : full
                                      ? '已达上限'
                                      : '确认补筹 +$amount',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 16)),
                        ),
                      ])));
        });
  }

  Widget _balance(String label, int chips, {bool gold = false}) => Expanded(
          child: Column(children: [
        Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
        const SizedBox(height: 5),
        FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('$chips',
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 26,
                    color: gold ? _gold : Colors.white))),
      ]));
}
