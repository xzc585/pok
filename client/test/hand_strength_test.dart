import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/models/game_models.dart';
import 'package:pok_client/models/hand_strength.dart';

List<CardModel> cards(String text) => text.isEmpty
    ? []
    : text.split(' ').map((s) => CardModel(rank: s[0], suit: s[1])).toList();

HandStrength evaluate(String hole, String board) =>
    HandStrength.evaluate(cards(hole), cards(board))!;

void main() {
  test('无底牌、残缺、非法或重复的牌均不显示牌力', () {
    final flop = cards('Js 5h 2c');
    expect(HandStrength.evaluate(null, flop), isNull);
    for (final hand in [
      '',
      'Ah',
      'Ah Kc Qc',
      'Js Ad',
      'As As',
      'Xh Ac',
      '5x Tc'
    ]) {
      expect(HandStrength.evaluate(cards(hand), flop), isNull);
    }
    for (final board in ['Js', 'Js 5h', 'Js 5h 2c 9c 6d Ks']) {
      expect(HandStrength.evaluate(cards('Ah Kc'), cards(board)), isNull);
    }
  });

  test('翻前只描述两张底牌，不高亮', () {
    expect(evaluate('Ac Ad', '').label, '口袋对子');
    expect(evaluate('Js Ts', '').label, '同花底牌');
    expect(evaluate('Ah Ks', '').label, '不同花');
    expect(evaluate('Ac Ad', '').bestFive, isEmpty);
  });

  for (final (label, hole, board) in [
    ('高牌', 'Ah Kc', 'Js 5h 2c'),
    ('一对', 'Ah Ac', 'Js 5h 2c'),
    ('两对', 'Ah Jc', 'Js 5h Ac'),
    ('三条', 'Ah Ac', 'As 5h 2c'),
    ('顺子', 'Ah 2c', '3s 5h 4c'),
    ('同花', 'Ah Kh', 'Jh 5h 2h'),
    ('葫芦', 'Ah Ac', 'As 5h 5c'),
    ('四条', 'Ah Ac', 'As Ad 5c'),
    ('同花顺', 'Ah 2h', '3h 5h 4h'),
    ('皇家同花顺', 'Ah Kh', 'Jh Qh Th'),
  ]) {
    test('翻牌正确识别$label', () {
      final result = evaluate(hole, board);
      expect(result.label, label);
      expect(result.bestFive, hasLength(5));
      expect(cards('$hole $board').every(result.contains), isTrue);
    });
  }

  for (final (scenario, hole, board, label, expected) in [
    ('六高顺子胜过 A2345', 'Ah 6c', '2s 3h 4d 5s', '顺子', '2s 3h 4d 5s 6c'),
    ('六张同花取最大五张', '2h Ah', 'Kh 7h Jh Th', '同花', 'Ah Kh 7h Jh Th'),
    ('同花优先于顺子', '7h 6h', 'Th 9h 8s 3h Qc', '同花', '7h 6h Th 9h 3h'),
    ('同花顺优先于更高顺子', '8h 7h', '6h 5h 4h 9s Tc', '同花顺', '8h 7h 6h 5h 4h'),
    ('两个三条取较大三条', 'Ah 2h', '2s Ac Ad 2d Jh', '葫芦', 'Ah Ac Ad 2s 2d'),
    ('三对优先大两对和最大踢脚', 'Kd 7h', 'Ks 7s 5h 5d Ac', '两对', 'Kd Ks 7h 7s Ac'),
    ('四条取最大踢脚', 'As 9h', '2c 2d 2h 2s Kd', '四条', '2c 2d 2h 2s As'),
    ('一对依次比较三张踢脚', 'Js 6d', '2c 2d Ah Kd 9s', '一对', '2c 2d Ah Kd Js'),
    ('高牌取点数最大的五张', 'As 3d', '2c 7d Th Kd 9s', '高牌', 'As Kd Th 9s 7d'),
    ('公共牌成顺时不多亮等价底牌', '7s 8s', '5h 6c 7d 8h 9c', '顺子', '5h 6c 7d 8h 9c'),
    ('两张底牌只能用其中一张成顺', 'Ah Ad', 'Ks Qd Jh Ts 3c', '顺子', 'Ad Ks Qd Jh Ts'),
  ]) {
    test(scenario, () {
      final result = evaluate(hole, board);
      expect(result.label, label);
      expect(result.bestFive, hasLength(5));
      final highlighted = cards('$hole $board').where(result.contains);
      expect(highlighted.map((c) => '${c.rank}${c.suit}'),
          unorderedEquals(expected.split(' ')));
    });
  }
}
