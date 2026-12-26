import 'package:flutter/foundation.dart';

import 'game_models.dart';
import 'hand_strength.dart';

/// A player may receive more than one award. Older results omit pool IDs.
typedef HandPayout = ({
  String name,
  String rank,
  int amount,
  bool mine,
  int? potIndex,
});

/// If betting ended early, the dealer still reveals the rest of the board.
/// These steps expose no synthetic player actions.
typedef ReplayStep = ({HandStreet phase, HandAction? event});

extension ActionDescription on HandAction {
  String get description => switch (action) {
        'small_blind' => '小盲 $paid',
        'big_blind' => '大盲 $paid',
        'check' => '过牌',
        'fold' => '弃牌',
        'call' => '跟注 $paid',
        'raise' => '加注至 $to',
        'all_in' => '全下至 $to',
        'cap' => '封顶至 $to',
        'refund' => '退回 $paid',
        _ => '',
      };
}

class HandHistoryEntry {
  HandHistoryEntry._({
    required this.session,
    required this.number,
    required this.pot,
    required this.board,
    required this.hole,
    required this.spectator,
    required this.folded,
    required this.payouts,
    required this.actions,
    required this.steps,
    required this.mySeat,
  });

  final int session;
  final int number;
  final int pot;
  final List<CardModel> board;
  final List<CardModel> hole;
  final bool spectator;
  final bool folded;
  final List<HandPayout> payouts;
  final List<String> actions;
  final List<ReplayStep> steps;
  final int? mySeat;

  late final strength = HandStrength.evaluate(hole, board);
  bool get participated => !spectator && hole.length == 2;
  bool get foldWin => payouts.any((p) => p.rank == '对手弃牌');
  int get received =>
      payouts.where((w) => w.mine).fold(0, (sum, w) => sum + w.amount);
}

/// A split pot counts as a win once. Only adjacent hands in a single session
/// with a known personal result can extend a streak.
class HandStats {
  const HandStats._(this.played, this.wins, this.biggestPayout, this.streak);
  final int played, wins, biggestPayout, streak;
  String get winRate => played == 0 ? '—' : '${(wins * 100 / played).round()}%';

  factory HandStats.fromNewest(List<HandHistoryEntry> entries) {
    var played = 0, wins = 0, biggest = 0, streak = 0, run = 0;
    HandHistoryEntry? previous;
    for (final hand in entries) {
      if (!hand.participated) {
        run = 0;
        continue;
      }
      played++;
      final received = hand.received;
      if (received <= 0) {
        run = 0;
        continue;
      }
      wins++;
      if (received > biggest) biggest = received;
      if (previous?.session != hand.session ||
          previous?.number != hand.number + 1) {
        run = 0;
      }
      run++;
      if (run > streak) streak = run;
      previous = hand;
    }
    return HandStats._(played, wins, biggest, streak);
  }
}

/// Owned by a single TableScreen. Never persists a whole room or an opponent's
/// hole cards, even if a result payload includes them.
class HandHistory extends ChangeNotifier {
  static const limit = 20;
  final _entries = <HandHistoryEntry>[];
  final _actions = <String>[];
  String? _roomCode;
  int _session = 1;
  int _number = 0;
  ({int seat, String phase, int bet})? _turn;

  List<HandHistoryEntry> get entries => List.unmodifiable(_entries);
  bool get myTurn => _turn != null;

  void observe(RoomState? room, HandResult? result,
      {required bool online, String? playerId}) {
    final previousTurn = myTurn;
    final changedTable = _roomCode != room?.roomCode;
    if (changedTable) {
      _roomCode = room?.roomCode;
      _entries.clear();
      _actions.clear();
      _turn = null;
      _number = 0;
      _session = 1;
    }
    if (!online || room == null) {
      // Never interpret a post-reconnect snapshot as an action acknowledgement.
      _turn = null;
      if (previousTurn || changedTable) notifyListeners();
      return;
    }

    final latest = _entries.firstOrNull;
    // Reconnecting can skip the waiting snapshot where handNumber resets to 0.
    // A live hand cannot be the one we already saw settle.
    final replayedNumber = latest != null &&
        latest.session == _session &&
        latest.number == room.handNumber &&
        (!room.isWaiting ||
            (room.phase == 'hand_over' &&
                !_sameBoard(latest.board, room.communityCards)));
    if (replayedNumber || _number != room.handNumber) {
      if (replayedNumber || room.handNumber < _number) _session++;
      _number = room.handNumber;
      _actions.clear();
      _turn = null;
    }
    final me = room.isSpectator
        ? null
        : room.seats
            .where((s) =>
                !s.isBot &&
                s.seat == room.yourSeat &&
                (playerId == null || s.id == playerId))
            .singleOrNull;
    _observeTurn(room, me);

    // The server sends the terminal room_state immediately before hand_result.
    // Require a matching table and board even if a hand number is supplied.
    final duplicate = latest?.session == _session && latest?.number == _number;
    if (result == null ||
        duplicate ||
        _number < 1 ||
        room.phase != 'hand_over' ||
        result.roomCode != room.roomCode ||
        (result.handNumber != null && result.handNumber != room.handNumber) ||
        !_sameBoard(result.communityCards, room.communityCards)) {
      if (previousTurn != myTurn || changedTable) notifyListeners();
      return;
    }
    final cards = me?.holeCards;
    final events = result.actions;
    final steps = <ReplayStep>[];
    if (events.isNotEmpty &&
        events.last.phase.cardCount <= result.communityCards.length) {
      for (final phase in HandStreet.values) {
        if (phase.cardCount > result.communityCards.length) break;
        final before = steps.length;
        for (final action in events.where((a) => a.phase == phase)) {
          steps.add((phase: phase, event: action));
        }
        if (steps.length == before && phase.index > events.last.phase.index) {
          steps.add((phase: phase, event: null));
        }
      }
    }
    _entries.insert(
        0,
        HandHistoryEntry._(
          session: _session,
          number: _number,
          pot: result.pot,
          board: List.unmodifiable(result.communityCards),
          hole: cards != null && cards.length == 2
              ? List.unmodifiable(cards)
              : const [],
          spectator: me == null,
          mySeat: me?.seat,
          folded: me?.folded == true,
          payouts: List.unmodifiable(result.winners.map((w) => (
                name: w.name,
                rank: w.handRank,
                potIndex: w.potIndex,
                amount: w.amount,
                mine: me != null && w.seat == me.seat && w.name == me.name,
              ))),
          steps: List.unmodifiable(steps),
          actions: me == null
              ? const []
              : List.unmodifiable(steps.isEmpty
                  ? _actions
                  : [
                      for (final action in events)
                        if (action.seat == me.seat && action.name == me.name)
                          '${action.phase.label} · ${action.description}'
                    ]),
        ));
    if (_entries.length > limit) _entries.removeLast();
    notifyListeners();
  }

  static bool _sameBoard(List<CardModel> a, List<CardModel> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].rank != b[i].rank || a[i].suit != b[i].suit) return false;
    }
    return true;
  }

  void _observeTurn(RoomState room, SeatModel? me) {
    if (me == null) {
      _turn = null;
      _actions.clear();
      return;
    }
    final before = _turn;
    final active = room.currentSeat == me.seat && room.legalActions != null;
    _turn = active ? (seat: me.seat, phase: room.phase, bet: me.bet) : null;
    if (before == null || before.seat != me.seat) return;
    if (active && before.phase == room.phase) return;

    // On a street change the server resets bets and most lastAction fields.
    // Skip missing actions rather than infer them from the stack or pot.
    final street = switch (before.phase) {
      'preflop' => '翻牌前',
      'flop' => '翻牌',
      'turn' => '转牌',
      'river' => '河牌',
      _ => null,
    };
    final action = switch (me.lastAction) {
      'fold' => '弃牌',
      'check' when room.phase == before.phase => '过牌',
      'call' when me.bet > before.bet => '跟注 ${me.bet - before.bet}',
      'raise' when me.bet > before.bet => '加注至 ${me.bet}',
      'all_in' when me.bet > before.bet =>
        '${me.allIn ? '全下' : '封顶'}至 ${me.bet}',
      _ => null,
    };
    if (street != null && action != null) _actions.add('$street · $action');
  }
}
