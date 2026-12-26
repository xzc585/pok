import 'game_models.dart';

/// A position on the full table leaderboard. Filters reuse the same row.
class StandingRow {
  const StandingRow._({
    required this.entry,
    required this.rank,
    required this.tied,
    required this.mine,
  });

  final RankingEntry entry;
  final int rank;
  final bool tied;
  final bool mine;

  String get netText => entry.net > 0 ? '+${entry.net}' : '${entry.net}';

  /// Inverse of the server equation: net = cashOut + chips - totalBuyIn.
  int? get cashOut {
    final amount = entry.net + entry.totalBuyIn - entry.chips;
    if (entry.chips < 0 || entry.totalBuyIn <= 0 || amount < 0) return null;
    return amount;
  }

  String get status {
    if (!entry.seated || entry.seat < 0) {
      return entry.connected ? '观战' : '离席';
    }
    if (!entry.connected) return '断线';
    return entry.isBot ? '机器人' : '在座';
  }
}

class Standings {
  Standings._(List<StandingRow> ranked, this.unsettled, this._roomCode)
      : rows = List.unmodifiable(ranked),
        players = List.unmodifiable(ranked.where((r) => !r.entry.isBot)),
        me = ranked.where((r) => r.mine).singleOrNull;

  static const rules = '净分 = 已带走筹码 + 当前筹码 − 累计带入（含补筹）。'
      '本桌按昵称累计，离席保留。开新局时筹码恢复初始值，手号和补筹次数清零，净分保留。';
  static const pendingNote = '本手尚未结算，净分暂不含底池中的筹码。';

  final List<StandingRow> rows;
  final List<StandingRow> players;
  final StandingRow? me;
  final bool unsettled;
  final String _roomCode;

  factory Standings.fromRoom(RoomState room, {String? playerId}) {
    // Every recorded buy-in is positive. A legacy seat-only snapshot cannot
    // distinguish starting stacks, rebuys or chips taken off the table.
    final entries = room.ranking.where((e) => e.totalBuyIn > 0).toList()
      ..sort((a, b) {
        final net = b.net.compareTo(a.net);
        if (net != 0) return net;
        final chips = b.chips.compareTo(a.chips);
        if (chips != 0) return chips;
        final name = a.name.compareTo(b.name);
        return name != 0 ? name : a.seat.compareTo(b.seat);
      });

    // The server keys lifetime records by nickname. Only a matching live seat
    // and connection can establish identity. A spectator has neither.
    final seat = room.isSpectator || playerId == null || playerId.isEmpty
        ? null
        : room.seats
            .where(
                (s) => s.seat == room.yourSeat && s.id == playerId && !s.isBot)
            .singleOrNull;
    final mine = seat == null
        ? null
        : entries
            .where((e) =>
                e.seated &&
                !e.isBot &&
                e.seat == seat.seat &&
                e.name == seat.name)
            .singleOrNull;

    final ranked = <StandingRow>[];
    var rank = 0;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final tiedBefore = i > 0 && entries[i - 1].net == entry.net;
      if (!tiedBefore) rank = i + 1;
      ranked.add(StandingRow._(
        entry: entry,
        rank: rank,
        tied: tiedBefore ||
            i + 1 < entries.length && entries[i + 1].net == entry.net,
        mine: identical(entry, mine),
      ));
    }
    return Standings._(ranked, !room.isWaiting, room.roomCode);
  }

  /// Share only the public scores. Do not export the room snapshot, chat,
  /// payment details, cards, or the identity of the device doing the copying.
  String shareText({bool playersOnly = false}) {
    final selected = playersOnly ? players : rows;
    final lines = [
      playersOnly ? 'POK · 本桌累计净分（仅真人，保留总榜名次）' : 'POK · 本桌累计净分',
      if (unsettled) pendingNote,
      if (selected.isEmpty) '暂无积分记录',
      for (final row in selected)
        '${row.tied ? '并列' : ''}第 ${row.rank} 名  ${_shareName(row.entry)}'
            '${row.entry.isBot ? '（机器人）' : ''}  ${row.netText} 分',
    ];
    return lines.join('\n');
  }

  // A user-supplied nickname must stay on one line and should not turn a
  // score report into a room invitation or a payment link.
  static final _controls =
      RegExp(r'[\x00-\x1F\x7F-\x9F\u2028-\u202E\u2066-\u2069]');
  static final _private = RegExp(r'://|收款|付款|支付|转账|二维码|\d{7,}');

  String _shareName(RankingEntry entry) {
    final name = entry.name.replaceAll(_controls, ' ').trim();
    if (name.isEmpty ||
        _private.hasMatch(name) ||
        (_roomCode.isNotEmpty &&
            name.toUpperCase().contains(_roomCode.toUpperCase()))) {
      return '匿名玩家';
    }
    return name;
  }
}
