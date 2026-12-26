import 'package:flutter/material.dart';

import '../models/game_models.dart';
import '../models/hand_history.dart';
import '../models/hand_strength.dart';
import 'playing_card.dart';

export '../models/hand_history.dart' show HandHistory;

const _gold = Color(0xFFFFD982);
const _muted = Color(0xFFB1CBBE);

Future<void> showHandHistorySheet(BuildContext context, HandHistory history) {
  FocusScope.of(context).unfocus();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFF0A211B),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _HistorySheet(history: history),
  );
}

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.history});
  final HandHistory history;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  @override
  void initState() {
    super.initState();
    widget.history.addListener(_onChange);
  }

  void _onChange() {
    if (widget.history.myTurn) {
      // The turn clock continues behind modal routes. Only dismiss this sheet.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        }
      });
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.history.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.history.entries;
    final stats = HandStats.fromNewest(entries);
    final headerCount = stats.played > 0 ? 1 : 0;
    return FractionallySizedBox(
      heightFactor: .88,
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 6, 8),
              child: Row(children: [
                const Expanded(
                  child: Text('牌局回顾',
                      style: TextStyle(
                        color: _gold,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      )),
                ),
                IconButton(
                  tooltip: '关闭回顾',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: _muted),
                ),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Text('本桌最近 ${HandHistory.limit} 手 · 仅保留收到的结算',
                  style: TextStyle(color: _muted, fontSize: 12)),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.history_rounded, color: _gold, size: 42),
                        SizedBox(height: 12),
                        Text('还没有结算记录', style: TextStyle(color: _muted)),
                      ]),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
                      itemCount: entries.length + headerCount,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        if (i < headerCount) return _StatsStrip(stats);
                        final entry = entries[i - headerCount];
                        return _HandTile(
                          key: ValueKey(entry),
                          entry: entry,
                          latest: i == headerCount,
                          showSession:
                              entries.first.session != entries.last.session,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip(this.stats);
  final HandStats stats;

  @override
  Widget build(BuildContext context) {
    Widget metric(String label, String value, {Color color = Colors.white}) =>
        Expanded(
            child: Column(children: [
          FittedBox(
              child: Text(label,
                  style: const TextStyle(color: _muted, fontSize: 12))),
          const SizedBox(height: 3),
          FittedBox(
              child: Text(value,
                  style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                      fontFeatures: const [FontFeature.tabularFigures()]))),
        ]));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
            colors: [Color(0xFF1A4739), Color(0xFF113329)]),
      ),
      child: Column(children: [
        Row(children: [
          metric('我参与', '${stats.played} 手'),
          metric('胜率', stats.winRate, color: const Color(0xFF98F1C1)),
          metric('单手最高', '${stats.biggestPayout}', color: _gold),
          metric('最长连胜', '${stats.streak} 手'),
        ]),
        const SizedBox(height: 8),
        Text('有 ${stats.wins} 手分得底池（含平分）。最高按单手分得总额计。',
            style: const TextStyle(color: _muted, fontSize: 11)),
      ]),
    );
  }
}

class _HandTile extends StatefulWidget {
  const _HandTile({
    super.key,
    required this.entry,
    required this.latest,
    required this.showSession,
  });
  final HandHistoryEntry entry;
  final bool latest;
  final bool showSession;

  @override
  State<_HandTile> createState() => _HandTileState();
}

class _HandTileState extends State<_HandTile> {
  int? _cursor;

  void _seek(int? index) {
    final opening = _cursor == null && index != null;
    setState(() => _cursor = index);
    if (!opening) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cursor == null) return;
      Scrollable.ensureVisible(context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    final hand = widget.entry;
    final cursor = _cursor;
    final position = [
      if (widget.showSession) '第 ${hand.session} 局',
      '第 ${hand.number} 手',
    ].join(' · ');
    final outcome = hand.spectator
        ? '观战'
        : !hand.participated
            ? '未参与'
            : hand.folded
                ? '已弃牌'
                : hand.received > 0
                    ? '我分得 ${hand.received}'
                    : '未获分配';
    final summary = hand.payouts.map((p) => p.name).toSet().join('、');
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(16)),
      side: BorderSide(color: Color(0xFF315344)),
    );
    return Material(
      color: const Color(0xFF13362B),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(hand),
        initiallyExpanded: widget.latest,
        shape: shape,
        collapsedShape: shape,
        iconColor: _gold,
        collapsedIconColor: _muted,
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: Wrap(spacing: 10, children: [
          Text(position,
              style: const TextStyle(
                fontSize: 15,
                color: Colors.white,
                fontWeight: FontWeight.w700,
              )),
          Text(cursor == null ? '底池 ${hand.pot}' : '逐步复盘',
              style: const TextStyle(
                fontSize: 15,
                color: _gold,
                fontWeight: FontWeight.w700,
              )),
        ]),
        subtitle: Text(
          cursor != null
              ? '第 ${cursor + 1} 步，共 ${hand.steps.length} 步'
              : summary.isEmpty
                  ? outcome
                  : '$outcome  ·  $summary',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: _muted),
        ),
        children: [
          const Divider(color: Color(0xFF365848), height: 16),
          if (cursor != null)
            _Playback(hand: hand, cursor: cursor, onSeek: _seek)
          else ...[
            if (hand.steps.isNotEmpty)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: _gold,
                  backgroundColor: const Color(0xFF204B3B),
                ),
                onPressed: () => _seek(0),
                icon: const Icon(Icons.replay_rounded, size: 20),
                label: const Text('逐步复盘'),
              ),
            const _Caption('公共牌'),
            if (hand.board.isNotEmpty)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final card in hand.board)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: PlayingCardWidget(
                          card: card,
                          width: 40,
                          highlighted: !hand.folded &&
                              (hand.strength?.contains(card) ?? false)),
                    ),
                ]),
              )
            else
              const Text('未发公共牌', style: TextStyle(color: _muted)),
            if (hand.hole.isNotEmpty) ...[
              const _Caption('我的底牌'),
              Row(children: [
                for (final card in hand.hole)
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: PlayingCardWidget(
                        card: card,
                        width: 36,
                        highlighted: !hand.folded &&
                            (hand.strength?.contains(card) ?? false)),
                  ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(hand.folded ? '已弃牌' : hand.strength?.label ?? '',
                      style: const TextStyle(
                          color: _gold, fontWeight: FontWeight.w700)),
                ),
              ]),
            ],
            if (hand.actions.isNotEmpty) ...[
              const _Caption('我的行动'),
              Text(hand.actions.join('   /   '),
                  style: const TextStyle(
                      color: Colors.white, height: 1.6, fontSize: 13)),
            ],
            const _Caption('底池分配'),
            for (final award in hand.payouts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Icon(Icons.emoji_events_outlined,
                      size: 18, color: award.mine ? _gold : _muted),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(award.mine ? '${award.name}（我）' : award.name,
                              style: TextStyle(
                                  color: award.mine ? _gold : Colors.white,
                                  fontWeight: FontWeight.w600)),
                          Text(
                              [
                                if (award.potIndex != null)
                                  award.potIndex == 0
                                      ? '主池'
                                      : '边池 ${award.potIndex}',
                                if (award.potIndex != null &&
                                    hand.payouts
                                            .where((p) =>
                                                p.potIndex == award.potIndex)
                                            .length >
                                        1)
                                  '平分',
                                award.rank,
                              ].join(' · '),
                              style:
                                  const TextStyle(fontSize: 12, color: _muted)),
                        ]),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    fit: FlexFit.loose,
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('分得 ${award.amount}',
                            style: const TextStyle(
                              color: _gold,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ))),
                  ),
                ]),
              ),
          ],
        ],
      ),
    );
  }
}

class _Playback extends StatelessWidget {
  const _Playback({
    required this.hand,
    required this.cursor,
    required this.onSeek,
  });

  final HandHistoryEntry hand;
  final int cursor;
  final ValueChanged<int?> onSeek;

  @override
  Widget build(BuildContext context) {
    final steps = hand.steps;
    final step = steps[cursor];
    final event = step.event;
    final board = hand.board.take(step.phase.cardCount).toList();
    final folded = steps
        .take(cursor + 1)
        .any((s) => s.event?.seat == hand.mySeat && s.event?.action == 'fold');
    final strength = folded ? null : HandStrength.evaluate(hand.hole, board);
    final last = cursor + 1 == steps.length;
    const mint = Color(0xFF98F1C1);
    final mine = event != null && event.seat == hand.mySeat;
    final actor = event == null
        ? '自动发牌'
        : [
            event.name,
            if (mine) '我',
            if (event.source == 'bot') '机器人',
            if (event.source == 'timeout') '超时',
            if (event.source == 'leave') '离席',
          ].join(' · ');
    final detail = event == null
        ? hand.foldWin
            ? '已因弃牌结束，补发公共牌'
            : '无人需要行动，补发公共牌'
        : event.description;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        for (final phase in HandStreet.values)
          if (steps.any((s) => s.phase == phase))
            Expanded(
                child: Semantics(
              selected: phase == step.phase,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: phase == step.phase ? _gold : _muted,
                  backgroundColor:
                      phase == step.phase ? const Color(0xFF494326) : null,
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () =>
                    onSeek(steps.indexWhere((s) => s.phase == phase)),
                child: FittedBox(child: Text(phase.label)),
              ),
            )),
      ]),
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(children: [
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: i < board.length
                  ? PlayingCardWidget(
                      card: board[i],
                      width: 38,
                      highlighted: strength?.contains(board[i]) ?? false)
                  : Container(
                      width: 38,
                      height: 54,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFF476F5F)),
                      ),
                    ),
            ),
        ]),
      ),
      if (hand.hole.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            const Text('我的底牌', style: TextStyle(color: _muted, fontSize: 12)),
            const SizedBox(width: 10),
            for (final c in hand.hole)
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: PlayingCardWidget(
                    card: c,
                    width: 28,
                    highlighted: strength?.contains(c) ?? false),
              ),
            Expanded(
                child: Text(folded ? '已弃牌' : strength?.label ?? '',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                        color: _gold, fontWeight: FontWeight.bold))),
          ]),
        ),
      const SizedBox(height: 10),
      Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0B271F),
            borderRadius: BorderRadius.circular(12),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                  child: Text(actor,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: mine ? mint : _muted, fontSize: 12))),
              const SizedBox(width: 6),
              Text('底池 ${event?.pot ?? hand.pot}',
                  style: const TextStyle(
                      color: _gold, fontSize: 13, fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 4),
            Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(detail,
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color:
                              event?.action == 'refund' ? mint : Colors.white,
                          fontSize: 15)),
                  if (event != null && event.paid > 0 && event.to != event.paid)
                    Text(
                        event.action == 'refund' || event.action == 'call'
                            ? '本轮投入 ${event.to}'
                            : '再付 ${event.paid}',
                        style: const TextStyle(color: _muted, fontSize: 12)),
                ]),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      LinearProgressIndicator(
        value: (cursor + 1) / steps.length,
        color: mint,
        backgroundColor: const Color(0xFF355A4D),
        minHeight: 3,
        semanticsLabel: '复盘进度',
      ),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
            child: TextButton(
          onPressed: cursor == 0 ? null : () => onSeek(cursor - 1),
          style: TextButton.styleFrom(
              foregroundColor: mint,
              disabledForegroundColor: const Color(0xFF709C8B),
              padding: EdgeInsets.zero),
          child: const FittedBox(child: Text('上一步')),
        )),
        Expanded(
            child: TextButton(
          onPressed: () => onSeek(null),
          style: TextButton.styleFrom(
              foregroundColor: _muted, padding: EdgeInsets.zero),
          child: const FittedBox(child: Text('回到结算')),
        )),
        Expanded(
            child: FilledButton(
          onPressed: () => onSeek(last ? 0 : cursor + 1),
          style: FilledButton.styleFrom(
              backgroundColor: mint,
              foregroundColor: const Color(0xFF0B271F),
              padding: EdgeInsets.zero),
          child: FittedBox(child: Text(last ? '从头看' : '下一步')),
        )),
      ]),
    ]);
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Text(text,
            style: const TextStyle(
              color: _muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            )),
      );
}
