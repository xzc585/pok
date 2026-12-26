class CardModel {
  final String rank;
  final String suit;

  const CardModel({required this.rank, required this.suit});

  factory CardModel.fromJson(Map<String, dynamic> json) => CardModel(
        rank: json['rank'] as String,
        suit: json['suit'] as String,
      );

  String get label {
    const ranks = {'T': '10', 'J': 'J', 'Q': 'Q', 'K': 'K', 'A': 'A'};
    return ranks[rank] ?? rank;
  }

  String get suitSymbol {
    switch (suit) {
      case 's':
        return '♠';
      case 'h':
        return '♥';
      case 'd':
        return '♦';
      case 'c':
        return '♣';
      default:
        return suit;
    }
  }

  bool get isRed => suit == 'h' || suit == 'd';
}

class LegalActions {
  final bool fold;
  final bool check;
  final bool call;
  final int callAmount;
  final bool raise;
  final int minRaise;
  final int maxRaise;
  final bool allIn;

  const LegalActions({
    required this.fold,
    required this.check,
    required this.call,
    required this.callAmount,
    required this.raise,
    required this.minRaise,
    required this.maxRaise,
    required this.allIn,
  });

  factory LegalActions.fromJson(Map<String, dynamic> json) => LegalActions(
        fold: json['fold'] as bool? ?? false,
        check: json['check'] as bool? ?? false,
        call: json['call'] as bool? ?? false,
        callAmount: json['callAmount'] as int? ?? 0,
        raise: json['raise'] as bool? ?? false,
        minRaise: json['minRaise'] as int? ?? 0,
        maxRaise: json['maxRaise'] as int? ?? 0,
        allIn: json['allIn'] as bool? ?? false,
      );
}

class RoomSettings {
  final int roundHands;
  final int roundHand;
  final int? nextBigBlind;
  final int? baseBigBlind;
  String get matchLabel => matchTitle(roundHands, roundHand);
  String get blindChange => nextBigBlind == null || nextBigBlind == bigBlind
      ? ''
      : '下手盲注 ${nextBigBlind! ~/ 2}/$nextBigBlind';
  final bool allowPreflopRaise;
  final int startingChips;
  final int smallBlind;
  final int bigBlind;
  final int maxRaise;
  final int maxSeats;

  const RoomSettings({
    this.roundHands = 0,
    this.roundHand = 0,
    this.nextBigBlind,
    this.baseBigBlind,
    this.allowPreflopRaise = false,
    required this.startingChips,
    required this.smallBlind,
    required this.bigBlind,
    required this.maxRaise,
    required this.maxSeats,
  });

  factory RoomSettings.fromJson(Map<String, dynamic>? json) => RoomSettings(
        roundHands: json?['roundHands'] as int? ?? 0,
        roundHand: json?['roundHand'] as int? ?? 0,
        nextBigBlind: json?['nextBigBlind'] as int?,
        baseBigBlind: json?['baseBigBlind'] as int?,
        allowPreflopRaise: json?['allowPreflopRaise'] == true,
        startingChips: json?['startingChips'] as int? ?? 1000,
        smallBlind: json?['smallBlind'] as int? ?? 5,
        bigBlind: json?['bigBlind'] as int? ?? 10,
        maxRaise: json?['maxRaise'] as int? ?? 200,
        maxSeats: json?['maxSeats'] as int? ?? 6,
      );
}

String matchTitle(int limit, int current) {
  if (limit != 10 && limit != 20) return '自由局';
  final type = limit == 20 ? '升盲' : '定局';
  return current == 0 ? '$limit 手$type' : '$type $current/$limit 手';
}

class RoomListItem {
  final int roundHands;
  final int roundHand;
  String get matchLabel => matchTitle(roundHands, roundHand);
  final bool allowPreflopRaise;
  final String roomCode;
  final String hostName;
  final String phase;
  final int playerCount;
  final int onlineCount;
  final int maxSeats;
  final int smallBlind;
  final int bigBlind;
  final int maxRaise;
  final bool joinable;
  final bool spectatable;

  const RoomListItem({
    this.roundHands = 0,
    this.roundHand = 0,
    this.allowPreflopRaise = false,
    required this.roomCode,
    required this.hostName,
    required this.phase,
    required this.playerCount,
    required this.onlineCount,
    required this.maxSeats,
    required this.smallBlind,
    required this.bigBlind,
    required this.maxRaise,
    required this.joinable,
    this.spectatable = true,
  });

  factory RoomListItem.fromJson(Map<String, dynamic> json) => RoomListItem(
        roundHands: json['roundHands'] as int? ?? 0,
        roundHand: json['roundHand'] as int? ?? 0,
        allowPreflopRaise: json['allowPreflopRaise'] == true,
        roomCode: json['roomCode'] as String? ?? '',
        hostName: json['hostName'] as String? ?? '',
        phase: json['phase'] as String? ?? 'waiting',
        playerCount: json['playerCount'] as int? ?? 0,
        onlineCount: json['onlineCount'] as int? ?? 0,
        maxSeats: json['maxSeats'] as int? ?? 6,
        smallBlind: json['smallBlind'] as int? ?? 5,
        bigBlind: json['bigBlind'] as int? ?? 10,
        maxRaise: json['maxRaise'] as int? ?? 200,
        joinable: json['joinable'] as bool? ?? false,
        spectatable: json['spectatable'] as bool? ?? true,
      );

  String get phaseLabel {
    switch (phase) {
      case 'waiting':
        return '等待中';
      case 'hand_over':
        return '局间';
      case 'preflop':
        return '翻前';
      case 'flop':
        return '翻牌';
      case 'turn':
        return '转牌';
      case 'river':
        return '河牌';
      case 'showdown':
        return '摊牌';
      default:
        return phase;
    }
  }
}

class SeatModel {
  final int seat;
  final String id;
  final String name;
  final int avatarId;
  final String? avatarUrl;
  final bool isBot;
  final int chips;
  final int bet;
  final bool folded;
  final bool allIn;
  final bool connected;
  final bool micOn;
  final bool isDealer;
  final bool isSmallBlind;
  final bool isBigBlind;
  final List<CardModel>? holeCards;
  final String? lastAction;

  const SeatModel({
    required this.seat,
    required this.id,
    required this.name,
    required this.avatarId,
    this.avatarUrl,
    required this.isBot,
    required this.chips,
    required this.bet,
    required this.folded,
    required this.allIn,
    required this.connected,
    this.micOn = false,
    required this.isDealer,
    required this.isSmallBlind,
    required this.isBigBlind,
    this.holeCards,
    this.lastAction,
  });

  factory SeatModel.fromJson(Map<String, dynamic> json) => SeatModel(
        seat: json['seat'] as int,
        id: json['id'] as String,
        name: json['name'] as String,
        avatarId: json['avatarId'] as int? ?? 0,
        avatarUrl: json['avatarUrl'] as String?,
        isBot: json['isBot'] as bool? ?? false,
        chips: json['chips'] as int? ?? 0,
        bet: json['bet'] as int? ?? 0,
        folded: json['folded'] as bool? ?? false,
        allIn: json['allIn'] as bool? ?? false,
        connected: json['connected'] as bool? ?? true,
        micOn: json['micOn'] as bool? ?? false,
        isDealer: json['isDealer'] as bool? ?? false,
        isSmallBlind: json['isSmallBlind'] as bool? ?? false,
        isBigBlind: json['isBigBlind'] as bool? ?? false,
        holeCards: (json['holeCards'] as List?)
            ?.map((e) => CardModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        lastAction: json['lastAction'] as String?,
      );
}

class RankingEntry {
  final int seat;
  final String name;
  final int avatarId;
  final int chips;
  final int net;
  final int totalBuyIn;
  final bool isBot;
  final bool connected;
  final bool seated;
  final int rebuyCount;

  const RankingEntry({
    required this.seat,
    required this.name,
    required this.avatarId,
    required this.chips,
    required this.net,
    required this.totalBuyIn,
    required this.isBot,
    required this.connected,
    required this.seated,
    this.rebuyCount = 0,
  });

  factory RankingEntry.fromJson(Map<String, dynamic> json) => RankingEntry(
        seat: json['seat'] as int? ?? -1,
        name: json['name'] as String,
        avatarId: json['avatarId'] as int? ?? 0,
        chips: json['chips'] as int? ?? 0,
        net: json['net'] as int? ?? 0,
        totalBuyIn: json['totalBuyIn'] as int? ?? 0,
        isBot: json['isBot'] as bool? ?? false,
        connected: json['connected'] as bool? ?? true,
        seated: json['seated'] as bool? ?? ((json['seat'] as int? ?? -1) >= 0),
        rebuyCount: json['rebuyCount'] as int? ?? 0,
      );
}

class SessionEndVote {
  final int seat;
  final String name;
  final String? choice;

  const SessionEndVote({
    required this.seat,
    required this.name,
    this.choice,
  });

  factory SessionEndVote.fromJson(Map<String, dynamic> json) => SessionEndVote(
        seat: json['seat'] as int? ?? -1,
        name: json['name'] as String? ?? '',
        choice: json['choice'] as String?,
      );

  String get choiceLabel {
    switch (choice) {
      case 'continue':
        return '准备继续';
      case 'new_game':
        return '开新一局';
      default:
        return '未选';
    }
  }
}

class ChatMessage {
  final String id;
  final int seat;
  final String name;
  final int avatarId;
  final String text;
  final int ts;
  final Map<String, dynamic>? voice;

  const ChatMessage({
    required this.id,
    required this.seat,
    required this.name,
    required this.avatarId,
    required this.text,
    required this.ts,
    this.voice,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String,
        seat: json['seat'] as int,
        name: json['name'] as String,
        avatarId: json['avatarId'] as int? ?? 0,
        text: json['text'] as String,
        ts: json['ts'] as int? ?? 0,
        voice: json['voice'] is Map
            ? Map<String, dynamic>.from(json['voice'] as Map)
            : null,
      );
}

class PropEvent {
  final int fromSeat;
  final int toSeat;
  final String prop;
  final String fromName;
  final String toName;
  final int ts;

  const PropEvent({
    required this.fromSeat,
    required this.toSeat,
    required this.prop,
    required this.fromName,
    required this.toName,
    required this.ts,
  });

  factory PropEvent.fromJson(Map<String, dynamic> json) => PropEvent(
        fromSeat: json['fromSeat'] as int,
        toSeat: json['toSeat'] as int,
        prop: json['prop'] as String,
        fromName: json['fromName'] as String? ?? '',
        toName: json['toName'] as String? ?? '',
        ts: json['ts'] as int? ?? 0,
      );

  String get label {
    switch (prop) {
      case 'egg':
        return '臭鸡蛋';
      case 'tomato':
        return '番茄';
      case 'flower':
        return '鲜花';
      case 'clap':
        return '鼓掌';
      case 'beer':
        return '干杯';
      case 'brick':
        return '板砖';
      default:
        return prop;
    }
  }
}

class RoomState {
  final String roomCode;
  final String hostId;
  final String phase;
  final RoomSettings settings;
  final int pot;
  final List<CardModel> communityCards;
  final List<SeatModel> seats;
  final List<RankingEntry> ranking;
  final List<ChatMessage> chat;
  final int? currentSeat;
  final int? dealerSeat;
  final int handNumber;
  final LegalActions? legalActions;
  final int? yourSeat;
  final List<int> readySeats;
  final bool awaitingReady;
  final bool youReady;
  final int? actionDeadline;
  final int actionTimeoutSec;
  final bool isSpectator;
  final int spectatorCount;

  /// 真人筹码归零或打满约定手数（表决中）。
  final bool sessionEnded;
  final String? sessionEndedBy;
  final List<SessionEndVote> sessionVotes;
  final String? yourSessionChoice;
  final bool sessionVoteMismatch;
  final int yourRebuyCount;
  final int maxRebuys;

  const RoomState({
    required this.roomCode,
    required this.hostId,
    required this.phase,
    required this.settings,
    required this.pot,
    required this.communityCards,
    required this.seats,
    required this.ranking,
    required this.chat,
    required this.currentSeat,
    required this.dealerSeat,
    required this.handNumber,
    required this.legalActions,
    required this.yourSeat,
    required this.readySeats,
    required this.awaitingReady,
    required this.youReady,
    this.actionDeadline,
    this.actionTimeoutSec = 30,
    this.isSpectator = false,
    this.spectatorCount = 0,
    this.sessionEnded = false,
    this.sessionEndedBy,
    this.sessionVotes = const [],
    this.yourSessionChoice,
    this.sessionVoteMismatch = false,
    this.yourRebuyCount = 0,
    this.maxRebuys = 10,
  });

  factory RoomState.fromJson(Map<String, dynamic> json) {
    final settings = json['settings'] != null
        ? RoomSettings.fromJson(json['settings'] as Map<String, dynamic>)
        : RoomSettings(
            startingChips: 1000,
            smallBlind: json['smallBlind'] as int? ?? 5,
            bigBlind: json['bigBlind'] as int? ?? 10,
            maxRaise: 200,
            maxSeats: json['maxSeats'] as int? ?? 6,
          );
    return RoomState(
      roomCode: json['roomCode'] as String,
      hostId: json['hostId'] as String,
      phase: json['phase'] as String,
      settings: settings,
      pot: json['pot'] as int? ?? 0,
      communityCards: (json['communityCards'] as List? ?? [])
          .map((e) => CardModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      seats: (json['seats'] as List? ?? [])
          .map((e) => SeatModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      ranking: (json['ranking'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          // The avatar card can display a reported net even for older rooms
          // without buy-in history. Only the full leaderboard requires both.
          .where((e) => e['net'] is int && e['name'] is String)
          .map(RankingEntry.fromJson)
          .toList(),
      chat: (json['chat'] as List? ?? [])
          .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
          .toList(),
      currentSeat: json['currentSeat'] as int?,
      dealerSeat: json['dealerSeat'] as int?,
      handNumber: json['handNumber'] as int? ?? 0,
      legalActions: json['legalActions'] != null
          ? LegalActions.fromJson(json['legalActions'] as Map<String, dynamic>)
          : null,
      yourSeat: json['yourSeat'] as int?,
      readySeats:
          (json['readySeats'] as List? ?? []).map((e) => e as int).toList(),
      awaitingReady: json['awaitingReady'] as bool? ?? false,
      youReady: json['youReady'] as bool? ?? false,
      actionDeadline: json['actionDeadline'] as int?,
      actionTimeoutSec: json['actionTimeoutSec'] as int? ?? 30,
      isSpectator: json['isSpectator'] as bool? ?? false,
      spectatorCount: json['spectatorCount'] as int? ?? 0,
      sessionEnded: json['sessionEnded'] as bool? ?? false,
      sessionEndedBy: json['sessionEndedBy'] as String?,
      sessionVotes: (json['sessionVotes'] as List? ?? [])
          .map((e) => SessionEndVote.fromJson(e as Map<String, dynamic>))
          .toList(),
      yourSessionChoice: json['yourSessionChoice'] as String?,
      sessionVoteMismatch: json['sessionVoteMismatch'] as bool? ?? false,
      yourRebuyCount: json['yourRebuyCount'] as int? ?? 0,
      maxRebuys: json['maxRebuys'] as int? ?? 10,
    );
  }

  bool get isWaiting => phase == 'waiting' || phase == 'hand_over';
  int get maxSeats => settings.maxSeats;
  int get rebuyAmount =>
      settings.startingChips >= 2 ? settings.startingChips ~/ 2 : 1;
  int get smallBlind => settings.smallBlind;
  int get bigBlind => settings.bigBlind;

  bool isSeatReady(int seat) => readySeats.contains(seat);
}

enum HandStreet {
  preflop('翻前', 0),
  flop('翻牌', 3),
  turn('转牌', 4),
  river('河牌', 5);

  const HandStreet(this.label, this.cardCount);
  final String label;
  final int cardCount;
}

/// One public action. Never retain the full wire message or player credentials.
class HandAction {
  const HandAction._(this.phase, this.seat, this.name, this.action, this.paid,
      this.to, this.pot, this.source);

  final HandStreet phase;
  final int seat;
  final String name;
  final String action;
  final int paid;
  final int to;
  final int pot;
  final String source;

  // The server sends either a complete trace or none. If a newer server adds
  // an unsupported action, fall back to the summary, not a partial replay.
  static List<HandAction> parseList(Object? raw) {
    if (raw is! List || raw.isEmpty) return const [];
    const actions = {
      'small_blind',
      'big_blind',
      'check',
      'fold',
      'call',
      'raise',
      'all_in',
      'cap',
      'refund',
    };
    const sources = {'player', 'timeout', 'bot', 'leave', 'system'};
    final trace = <HandAction>[];
    final phases = HandStreet.values.asNameMap();
    for (final row in raw) {
      if (row is! Map<String, dynamic>) return const [];
      final phase = phases[row['phase']];
      final seat = row['seat'];
      final name = row['name'];
      final paid = row['paid'];
      final to = row['to'];
      final pot = row['pot'];
      if (phase == null ||
          (trace.isNotEmpty && phase.index < trace.last.phase.index) ||
          seat is! int ||
          seat < 0 ||
          seat >= 6 ||
          name is! String ||
          name.isEmpty ||
          paid is! int ||
          paid < 0 ||
          to is! int ||
          to < 0 ||
          pot is! int ||
          pot < 0 ||
          !actions.contains(row['action']) ||
          !sources.contains(row['source'])) {
        return const [];
      }
      trace.add(HandAction._(phase, seat, name, row['action'] as String, paid,
          to, pot, row['source'] as String));
    }
    return List.unmodifiable(trace);
  }
}

class HandResult {
  final String roomCode;
  final int? handNumber;
  final List<HandAction> actions;
  final List<HandWinner> winners;
  final List<CardModel> communityCards;
  final int pot;

  const HandResult({
    required this.roomCode,
    this.handNumber,
    this.actions = const [],
    required this.winners,
    required this.communityCards,
    required this.pot,
  });

  // Keep the original pot-by-pot rows for the detailed review.
  String get payoutSummary {
    final totals = <(int, String), int>{};
    final labels = <(int, String), String>{};
    for (final w in winners) {
      if (w.amount <= 0) continue;
      final key = (w.seat, w.name);
      totals[key] = (totals[key] ?? 0) + w.amount;
      labels[key] = w.handRank;
    }
    return totals.entries.map((e) {
      final rank = labels[e.key]!;
      final text = '${e.key.$2} 分得 ${e.value}';
      return rank.isEmpty ? text : '$text · $rank';
    }).join('   ');
  }

  factory HandResult.fromJson(Map<String, dynamic> json) => HandResult(
        roomCode: json['roomCode'] as String,
        handNumber: json['handNumber'] as int?,
        actions: HandAction.parseList(json['actions']),
        winners: (json['winners'] as List? ?? [])
            .map((e) => HandWinner.fromJson(e as Map<String, dynamic>))
            .toList(),
        communityCards: (json['communityCards'] as List? ?? [])
            .map((e) => CardModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        pot: json['pot'] as int? ?? 0,
      );
}

class HandWinner {
  final int? potIndex;
  final int seat;
  final String name;
  final int amount;
  final String handRank;
  final List<CardModel> holeCards;

  const HandWinner({
    this.potIndex,
    required this.seat,
    required this.name,
    required this.amount,
    required this.handRank,
    required this.holeCards,
  });

  factory HandWinner.fromJson(Map<String, dynamic> json) => HandWinner(
        potIndex: json['potIndex'] as int?,
        seat: json['seat'] as int,
        name: json['name'] as String,
        amount: json['amount'] as int,
        handRank: json['handRank'] as String,
        holeCards: (json['holeCards'] as List? ?? [])
            .map((e) => CardModel.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

const avatarColors = [
  ColorData(0xFF2E7D32),
  ColorData(0xFF1565C0),
  ColorData(0xFF6A1B9A),
  ColorData(0xFFC62828),
  ColorData(0xFFEF6C00),
  ColorData(0xFF00838F),
  ColorData(0xFF4527A0),
  ColorData(0xFF558B2F),
  ColorData(0xFFAD1457),
  ColorData(0xFF37474F),
  ColorData(0xFF5D4037),
  ColorData(0xFF00695C),
];

class ColorData {
  final int value;
  const ColorData(this.value);
}

const propOptions = [
  ('egg', '臭鸡蛋'),
  ('tomato', '番茄'),
  ('flower', '鲜花'),
  ('clap', '鼓掌'),
  ('beer', '干杯'),
  ('brick', '板砖'),
];
