import 'package:flutter/material.dart';

import '../models/hand_history.dart';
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
                      itemCount: entries.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _HandTile(
                        entry: entries[i],
                        latest: i == 0,
                        showSession:
                            entries.first.session != entries.last.session,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HandTile extends StatelessWidget {
  const _HandTile({
    required this.entry,
    required this.latest,
    required this.showSession,
  });
  final HandHistoryEntry entry;
  final bool latest;
  final bool showSession;

  @override
  Widget build(BuildContext context) {
    final hand = entry;
    final position = [
      if (showSession) '第 ${hand.session} 局',
      '第 ${hand.number} 手',
    ].join(' · ');
    final outcome = hand.spectator
        ? '观战'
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
        initiallyExpanded: latest,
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
          Text('底池 ${hand.pot}',
              style: const TextStyle(
                fontSize: 15,
                color: _gold,
                fontWeight: FontWeight.w700,
              )),
        ]),
        subtitle: Text(
          summary.isEmpty ? outcome : '$outcome  ·  $summary',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: _muted),
        ),
        children: [
          const Divider(color: Color(0xFF365848), height: 16),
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
            const _Caption('已记录的行动'),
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
                        Text(award.rank,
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
      ),
    );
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
