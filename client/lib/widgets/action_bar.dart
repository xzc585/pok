import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/game_models.dart';

const _gold = Color(0xFFFFD67D);
const _green = Color(0xFF21634C);
const _red = Color(0xFF692F3B);

class ActionBar extends StatefulWidget {
  static double heightFor(LegalActions legal) =>
      legal.raise && legal.maxRaise > legal.minRaise ? 144 : 78;

  const ActionBar({
    super.key,
    required this.room,
    required this.enabled,
    required this.onAction,
  });

  final RoomState room;
  final bool enabled;
  final void Function(String action, {int? amount}) onAction;

  @override
  State<ActionBar> createState() => _ActionBarState();
}

typedef _Confirmation = ({
  String action,
  int? amount,
  String label,
  String message,
});

class _ActionBarState extends State<ActionBar> {
  int? _raiseTo;
  bool _sent = false;
  _Confirmation? _confirm;

  @override
  void didUpdateWidget(covariant ActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.room;
    final next = widget.room;
    // Older servers broadcast the turn before broadcasting its deadline.
    // A null -> timestamp update must not unlock a second action.
    if (old.handNumber != next.handNumber ||
        old.phase != next.phase ||
        old.yourSeat != next.yourSeat ||
        old.currentSeat != next.currentSeat ||
        (old.actionDeadline != null &&
            old.actionDeadline != next.actionDeadline) ||
        oldWidget.enabled != widget.enabled) {
      _sent = false;
      _raiseTo = null;
      _confirm = null;
    }
    // A rebuy can change an all-in into a capped raise without changing
    // the legal target. Never keep the previous cost confirmation open.
    if (_confirm != null) {
      final before = old.seats.where((s) => s.seat == old.yourSeat).firstOrNull;
      final after =
          next.seats.where((s) => s.seat == next.yourSeat).firstOrNull;
      if (before?.chips != after?.chips || before?.bet != after?.bet) {
        _confirm = null;
      }
    }
    if (old.legalActions?.minRaise != next.legalActions?.minRaise ||
        old.legalActions?.maxRaise != next.legalActions?.maxRaise ||
        old.legalActions?.callAmount != next.legalActions?.callAmount) {
      _raiseTo = null;
      _confirm = null;
    }
  }

  void _select(int target, {bool vibrate = true}) {
    if (target == _raiseTo || _sent || !widget.enabled) return;
    if (vibrate) HapticFeedback.selectionClick();
    setState(() => _raiseTo = target);
  }

  void _ask(String action, String label, String message, {int? amount}) {
    if (_sent || !widget.enabled) return;
    HapticFeedback.selectionClick();
    setState(() => _confirm = (
          action: action,
          amount: amount,
          label: label,
          message: message,
        ));
  }

  void _send(String action, {int? amount}) {
    if (_sent || !widget.enabled) return;
    setState(() => _sent = true);
    HapticFeedback.lightImpact();
    // TableScreen plays the action sound on the server's acknowledgement.
    widget.onAction(action, amount: amount);
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final legal = room.legalActions;
    final me = room.seats.where((s) => s.seat == room.yourSeat).firstOrNull;
    if (legal == null || me == null || room.currentSeat != me.seat) {
      return const SizedBox.shrink();
    }
    final adjustable = legal.raise && legal.maxRaise > legal.minRaise;
    final target = adjustable
        ? (_raiseTo ?? legal.minRaise).clamp(legal.minRaise, legal.maxRaise)
        : legal.maxRaise;
    final pending = _confirm;
    return Container(
      height: ActionBar.heightFor(legal),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF123527), Color(0xFF0A211A)],
        ),
        border: Border(top: BorderSide(color: Color(0x77C9A227))),
      ),
      child: !widget.enabled || _sent
          ? Center(
              child: Text(widget.enabled ? '已出手，等待同步…' : '正在重新连接…',
                  style: const TextStyle(color: _gold)),
            )
          : Column(
              children: [
                Expanded(
                  child: pending == null && adjustable
                      ? _controls(context, legal, me.bet, target)
                      : _hint(pending?.message ?? _explanation(me, legal)),
                ),
                SizedBox(
                  height: 48,
                  child: pending == null
                      ? _actions(legal, me, target)
                      : _confirmation(pending),
                ),
              ],
            ),
    );
  }

  String _explanation(SeatModel me, LegalActions legal) {
    if (legal.call && legal.callAmount == me.chips) return '跟注将用完剩余筹码';
    if (legal.allIn && !legal.raise) return '剩余筹码只够全下加注';
    if (legal.raise) return '本轮仅可加注至 ${legal.maxRaise}';
    final room = widget.room;
    final opponents = room.seats.where((s) => s.seat != me.seat && !s.folded);
    if (legal.call && opponents.isNotEmpty && opponents.every((s) => s.allIn)) {
      return '其他玩家已全下，只能跟注或弃牌';
    }
    if (room.phase == 'preflop' &&
        !room.settings.allowPreflopRaise &&
        !me.isBigBlind) {
      return '翻牌前仅大盲位可加注';
    }
    return '本轮加注已封顶';
  }

  Widget _hint(String message) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(message,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFFE4DAB8),
                fontWeight: FontWeight.w500,
              )),
        ),
      );

  Widget _controls(
      BuildContext context, LegalActions legal, int bet, int target) {
    final min = legal.minRaise;
    final max = legal.maxRaise;
    // callAmount is incremental. The wire protocol expects the final street bet.
    final level = bet + legal.callAmount;
    final afterCall = widget.room.pot + legal.callAmount;
    final half = level + (afterCall / 2).round();
    final full = level + afterCall;
    // Show only distinct legal choices; never label a capped raise as a full pot.
    final options = {
      min: '最小',
      if (half > min && half < max) half: '半池',
      if (full > min && full < max) full: '满池',
      max: '最大',
    };
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 130);
    return Column(
      children: [
        SizedBox(
          height: 36,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final option in options.entries) ...[
                if (option.key != min) const SizedBox(width: 6),
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: target == option.key,
                    child: GestureDetector(
                      onTap: () => _select(option.key),
                      child: AnimatedContainer(
                        duration: duration,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: target == option.key
                              ? const Color(0xFF58491D)
                              : const Color(0xFF1A4436),
                          border: Border.all(
                              color: target == option.key
                                  ? _gold
                                  : const Color(0xFF386153)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('${option.value} ${option.key}',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                color: target == option.key
                                    ? _gold
                                    : const Color(0xFFE9F0E9),
                              )),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              IconButton(
                tooltip: '减少 1 筹码',
                onPressed: target > min ? () => _select(target - 1) : null,
                color: _gold,
                disabledColor: const Color(0xFF597468),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Expanded(
                child: Slider(
                  value: target.toDouble(),
                  min: min.toDouble(),
                  max: max.toDouble(),
                  activeColor: _gold,
                  inactiveColor: const Color(0xFF426457),
                  semanticFormatterCallback: (value) => '加注至 ${value.round()}',
                  onChanged: (value) => _select(value.round(), vibrate: false),
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
              IconButton(
                tooltip: '增加 1 筹码',
                onPressed: target < max ? () => _select(target + 1) : null,
                color: _gold,
                disabledColor: const Color(0xFF597468),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(LegalActions legal, SeatModel me, int target) {
    final call = legal.callAmount;
    final callAll = call == me.chips;
    final pay = target - me.bet;
    final capped = target == legal.maxRaise;
    final useAllIn = capped && legal.allIn;
    final label = pay == me.chips
        ? '全下'
        : capped
            ? '封顶'
            : '加注';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (legal.fold) ...[
          _button('弃牌', _red, () {
            if (legal.check) {
              _ask('fold', '弃牌', '现在可以免费过牌，仍要弃牌吗？');
            } else {
              _send('fold');
            }
          }, flex: 2),
          const SizedBox(width: 8),
        ],
        if (legal.check) _button('过牌', _green, () => _send('check')),
        if (legal.call)
          _button('${callAll ? '全下跟注' : '跟注'} $call', _green, () {
            if (callAll) {
              _ask('call', '跟注', '跟注 $call 将用完剩余筹码');
            } else {
              _send('call');
            }
          }, detail: '本轮共 ${me.bet + call}'),
        if (legal.raise || legal.allIn) ...[
          const SizedBox(width: 8),
          _button('$label至 $target', _gold, () {
            if (capped) {
              _ask(useAllIn ? 'all_in' : 'raise', label,
                  '$label至 $target  ·  再付 $pay  ·  剩余 ${me.chips - pay}',
                  amount: useAllIn ? null : target);
            } else {
              _send('raise', amount: target);
            }
          }, detail: '再付 $pay', remaining: me.chips - pay, flex: 4),
        ],
      ],
    );
  }

  Widget _confirmation(_Confirmation pending) {
    final fold = pending.action == 'fold';
    final confirm = _button('确认${pending.label}', fold ? _red : _gold,
        () => _send(pending.action, amount: pending.amount),
        flex: pending.action == 'call' ? 2 : 3);
    final cancel = _button('返回', _green, () => setState(() => _confirm = null));
    // Do not put the confirmation directly under the triggering button.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fold ? cancel : confirm,
        const SizedBox(width: 8),
        fold ? confirm : cancel,
      ],
    );
  }

  Widget _button(String label, Color color, VoidCallback onTap,
      {String? detail, int? remaining, int flex = 3}) {
    return Expanded(
      flex: flex,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor:
              color == _gold ? const Color(0xFF332509) : Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16, height: 1.25)),
              if (detail != null)
                DefaultTextStyle.merge(
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 12,
                    height: 1.35,
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(detail),
                    if (remaining != null) ...[
                      const SizedBox(width: 6),
                      Text('余 $remaining'),
                    ],
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
