import 'game_models.dart';

/// 仅按自己的两张底牌和已发公共牌判型，不预测后续牌。
class HandStrength {
  const HandStrength._(this.label, this.bestFive);

  final String label;
  final List<CardModel> bestFive;

  bool contains(CardModel card) => bestFive.any(
        (c) => c.rank == card.rank && c.suit == card.suit,
      );

  static HandStrength? evaluate(
    List<CardModel>? hole,
    List<CardModel> community,
  ) {
    if (hole == null || hole.length != 2) return null;
    if (community.isNotEmpty &&
        (community.length < 3 || community.length > 5)) {
      return null;
    }
    final cards = [...hole, ...community];
    final seen = <(String, String)>{};
    for (final c in cards) {
      if (c.rank.length != 1 ||
          !_ranks.contains(c.rank) ||
          c.suit.length != 1 ||
          !'shdc'.contains(c.suit) ||
          !seen.add((c.rank, c.suit))) {
        return null;
      }
    }
    if (community.isEmpty) {
      final label = hole.first.rank == hole.last.rank
          ? '口袋对子'
          : hole.first.suit == hole.last.suit
              ? '同花底牌'
              : '不同花';
      return HandStrength._(label, const []);
    }

    _Score? best;
    late List<CardModel> selected;
    for (final five in _combinations(cards)) {
      final score = _score(five);
      if (best == null || _beats(score, best)) {
        best = score;
        selected = five;
      }
    }
    return HandStrength._(best!.kind.label, List.unmodifiable(selected));
  }
}

const _ranks = '23456789TJQKA';

// 底牌排在最前，优先尝试去掉底牌。同分时保留第一组，避免多亮可替换的牌。
Iterable<List<CardModel>> _combinations(List<CardModel> cards) sync* {
  if (cards.length == 5) {
    yield cards;
    return;
  }
  for (var i = 0; i < cards.length; i++) {
    if (cards.length == 6) {
      yield [...cards]..removeAt(i);
    } else {
      for (var j = i + 1; j < cards.length; j++) {
        yield [...cards]
          ..removeAt(j)
          ..removeAt(i);
      }
    }
  }
}

// 顺序和比较规则与 server/src/game/handEval.ts 一致，花色不破平局。
enum _Kind {
  high('高牌'),
  pair('一对'),
  twoPair('两对'),
  trips('三条'),
  straight('顺子'),
  flush('同花'),
  fullHouse('葫芦'),
  quads('四条'),
  straightFlush('同花顺'),
  royalFlush('皇家同花顺');

  const _Kind(this.label);
  final String label;
}

typedef _Score = ({_Kind kind, List<int> ranks});

_Score _score(List<CardModel> cards) {
  final counts = <int, int>{};
  for (final card in cards) {
    final value = _ranks.indexOf(card.rank) + 2;
    counts[value] = (counts[value] ?? 0) + 1;
  }
  // 先按张数再按点数降序，踢脚牌自然排在后面。
  final ranks = counts.keys.toList()
    ..sort((a, b) {
      final diff = counts[b]! - counts[a]!;
      return diff != 0 ? diff : b - a;
    });
  if (ranks.length == 5) {
    final flush = cards.every((card) => card.suit == cards.first.suit);
    final wheel = ranks.first == 14 && ranks[1] == 5;
    if (wheel || ranks.first - ranks.last == 4) {
      final high = wheel ? 5 : ranks.first;
      final kind = !flush
          ? _Kind.straight
          : high == 14
              ? _Kind.royalFlush
              : _Kind.straightFlush;
      return (kind: kind, ranks: [high]);
    }
    return (kind: flush ? _Kind.flush : _Kind.high, ranks: ranks);
  }
  final kind = switch ((counts[ranks.first], counts[ranks[1]])) {
    (4, _) => _Kind.quads,
    (3, 2) => _Kind.fullHouse,
    (3, _) => _Kind.trips,
    (2, 2) => _Kind.twoPair,
    _ => _Kind.pair,
  };
  return (kind: kind, ranks: ranks);
}

bool _beats(_Score a, _Score b) {
  if (a.kind != b.kind) return a.kind.index > b.kind.index;
  for (var i = 0; i < a.ranks.length; i++) {
    if (a.ranks[i] != b.ranks[i]) return a.ranks[i] > b.ranks[i];
  }
  return false;
}
