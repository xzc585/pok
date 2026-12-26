import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { PokerEngine, STARTING_CHIPS } from './PokerEngine.js';
import type { SeatPlayer } from './PokerEngine.js';

function makePlayer(seat: number, name: string, isBot = false): SeatPlayer {
  return {
    seat,
    id: `p-${seat}`,
    name,
    avatarId: seat % 12,
    avatarUrl: null,
    reconnectToken: `tok-${seat}`,
    isBot,
    chips: STARTING_CHIPS,
    bet: 0,
    totalBet: 0,
    folded: false,
    allIn: false,
    holeCards: [],
    connected: true,
    lastAction: null,
  };
}

describe('结算复盘', () => {
  it('只记录成功的公开动作，最后一次弃牌和返还按先后顺序入账，下一手相互独立', () => {
    const e = new PokerEngine();
    e.seats = [makePlayer(0, '甲'), makePlayer(3, '乙', true)];
    e.startHand();
    assert.equal(e.applyAction(0, 'check').ok, false);
    assert.equal(e.applyAction(3, 'raise', 30).ok, false);
    assert.ok(e.applyAction(0, 'call').ok);
    assert.ok(e.applyAction(3, 'all_in').ok);
    assert.ok(e.applyAction(0, 'fold', undefined, 'timeout').ok);
    const first = e.lastResult!;
    assert.equal(first.handNumber, 1);
    assert.equal(first.pot, 20);
    assert.equal(first.winners[0].amount, 20);
    assert.equal(first.winners[0].potIndex, 0);
    assert.equal(e.seats[1].chips, STARTING_CHIPS + 10);
    assert.deepEqual(first.actions, [
      { phase: 'preflop', seat: 0, name: '甲', action: 'small_blind', paid: 5, to: 5, pot: 5, source: 'system' },
      { phase: 'preflop', seat: 3, name: '乙', action: 'big_blind', paid: 10, to: 10, pot: 15, source: 'system' },
      { phase: 'preflop', seat: 0, name: '甲', action: 'call', paid: 5, to: 10, pot: 20, source: 'player' },
      { phase: 'preflop', seat: 3, name: '乙', action: 'cap', paid: 200, to: 210, pot: 220, source: 'bot' },
      { phase: 'preflop', seat: 0, name: '甲', action: 'fold', paid: 0, to: 10, pot: 220, source: 'timeout' },
      { phase: 'preflop', seat: 3, name: '乙', action: 'refund', paid: 200, to: 10, pot: 20, source: 'system' },
    ]);

    e.startHand();
    assert.equal(e.lastResult, null);
    assert.ok(e.applyAction(3, 'fold', undefined, 'leave').ok);
    const second = e.lastResult as typeof first | null;
    assert.equal(second?.handNumber, 2);
    assert.equal(second?.actions?.length, 4);
    assert.equal(second?.actions?.[2].source, 'leave');
    assert.equal(second?.pot, 10);
    assert.equal(first.actions?.length, 6);
  });

  it('两人仅下盲注便结束，记录实付和退款，不伪造公共牌阶段的操作', () => {
    const e = new PokerEngine();
    e.seats = [{ ...makePlayer(0, '甲'), chips: 3 }, { ...makePlayer(1, '乙'), chips: 8 }];
    e.startHand();
    assert.equal(e.lastResult?.communityCards.length, 5);
    assert.deepEqual(e.lastResult?.actions?.map(a => [a.phase, a.action, a.paid, a.to, a.pot]), [
      ['preflop', 'small_blind', 3, 3, 3],
      ['preflop', 'big_blind', 8, 8, 11],
      ['preflop', 'refund', 5, 3, 6],
    ]);
    assert.equal(e.lastResult?.pot, 6);
  });

  it('三人局中第二高注弃牌，其已投入额仍与最高注组成边池', (t) => {
    t.mock.method(Math, 'random', () => 0.99);
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.seats = [{ ...makePlayer(0, '短筹'), chips: 15 }, makePlayer(1, '小盲'), makePlayer(2, '大盲')];
    e.startHand();
    // 原始牌堆按顺序发牌，短筹为梅花 AK，主池由短筹赢得。
    assert.ok(e.applyAction(0, 'all_in').ok);
    assert.ok(e.applyAction(1, 'raise', 30).ok);
    assert.ok(e.applyAction(2, 'raise', 70).ok);
    assert.ok(e.applyAction(1, 'fold').ok);
    const result = e.lastResult!;
    assert.deepEqual(result.actions?.slice(-2).map(a => [a.action, a.seat, a.paid, a.to, a.pot]), [
      ['fold', 1, 0, 30, 115],
      ['refund', 2, 40, 30, 75],
    ]);
    assert.equal(result.pot, 75);
    assert.deepEqual(result.winners.map(w => [w.potIndex, w.seat, w.amount]), [[0, 0, 45], [1, 2, 30]]);
    assert.deepEqual(e.seats.map(p => p.chips), [45, 970, 1000]);
  });

  it('主池平分的两人共用同一池号，同一人可另赢边池。过牌保留真实轮次', (t) => {
    t.mock.method(Math, 'random', () => 0.99);
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.seats = [{ ...makePlayer(0, '甲'), chips: 15 }, makePlayer(1, '乙'), makePlayer(2, '丙')];
    e.startHand();
    // 公共牌 7♣ 6♣ 5♣ 3♣ A♦。
    e.seats[0].holeCards = [{ rank: 'A', suit: 's' }, { rank: 'K', suit: 's' }];
    e.seats[1].holeCards = [{ rank: 'A', suit: 'h' }, { rank: 'K', suit: 'd' }];
    e.seats[2].holeCards = [{ rank: 'Q', suit: 's' }, { rank: 'J', suit: 's' }];
    assert.ok(e.applyAction(0, 'all_in').ok);
    assert.ok(e.applyAction(1, 'raise', 30).ok);
    assert.ok(e.applyAction(2, 'call').ok);
    for (const phase of ['flop', 'turn', 'river']) {
      assert.equal(e.phase, phase);
      assert.ok(e.applyAction(1, 'check', undefined, 'timeout').ok);
      assert.ok(e.applyAction(2, 'check').ok);
    }
    const result = e.lastResult!;
    assert.deepEqual(result.actions?.slice(2, 5).map(a => [a.action, a.paid, a.to]), [
      ['all_in', 15, 15], ['raise', 25, 30], ['call', 20, 30],
    ]);
    assert.deepEqual(result.actions?.slice(5).map(a => [a.phase, a.action, a.source, a.pot]),
      ['flop', 'turn', 'river'].flatMap(phase => [
        [phase, 'check', 'timeout', 75], [phase, 'check', 'player', 75],
      ]));
    assert.deepEqual(result.winners.map(w => [w.potIndex, w.seat, w.amount]), [
      [0, 0, 23], [0, 1, 22], [1, 1, 30],
    ]);
    assert.equal(result.pot, 75);
  });

  it('极端连续加注不无限积累日志，超限仍正常结算', () => {
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.maxRaiseSize = 100000;
    e.bigBlind = 2;
    e.smallBlind = 1;
    e.seats = [0, 1].map(i => ({ ...makePlayer(i, String(i)), chips: 10000 }));
    e.startHand();
    for (let i = 0; i < 520; i++) assert.ok(e.applyAction(e.currentSeat!, 'raise').ok);
    assert.ok(e.applyAction(e.currentSeat!, 'fold').ok);
    assert.equal(e.lastResult?.actions, undefined);
    assert.equal(e.lastResult?.pot, 2080);
    assert.equal(e.seats[0].chips + e.seats[1].chips, 20000);
  });
});

describe('PokerEngine', () => {
  it('starts a hand and deals hole cards', () => {
    const e = new PokerEngine();
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B'), makePlayer(2, 'Bot', true)];
    e.startHand();
    assert.equal(e.phase, 'preflop');
    assert.equal(e.seats.filter((p) => p.holeCards.length === 2).length, 3);
    assert.ok(e.currentSeat !== null);
    assert.ok(e.snapshot().pot >= e.smallBlind + e.bigBlind);
  });

  it('ends hand when all but one fold', () => {
    const e = new PokerEngine();
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B')];
    e.startHand();
    const first = e.currentSeat!;
    const other = e.seats.find((p) => p.seat !== first)!.seat;
    const r = e.applyAction(first, 'fold');
    assert.equal(r.ok, true);
    if (e.phase !== 'hand_over') {
      e.applyAction(e.currentSeat!, 'fold');
    }
    assert.equal(e.phase, 'hand_over');
    assert.ok(e.lastResult);
    // 提前弃牌结束也发满 5 张公共牌
    assert.equal(e.communityCards.length, 5);
    assert.equal(e.lastResult!.communityCards.length, 5);
    void other;
  });

  it('preflop: only big blind may raise; middle seats call/fold only', () => {
    const e = new PokerEngine();
    e.maxRaiseSize = 200;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B'), makePlayer(2, 'C')];
    e.startHand();
    assert.equal(e.currentSeat, 0);
    const utg = e.getLegalActions(0)!;
    assert.equal(utg.raise, false);
    assert.equal(utg.call, true);
    assert.equal(utg.allIn, false);
    assert.equal(e.applyAction(0, 'raise', 20).ok, false);
    assert.equal(e.applyAction(0, 'all_in').ok, false);
    e.applyAction(0, 'call');
    assert.equal(e.currentSeat, 1);
    const sb = e.getLegalActions(1)!;
    assert.equal(sb.raise, false);
    e.applyAction(1, 'call');
    assert.equal(e.currentSeat, 2);
    const bb = e.getLegalActions(2)!;
    assert.equal(bb.check, true);
    assert.equal(bb.raise, true);
  });

  it('开放翻前加注后，四人跨空座轮转，后位反加仍需前位回应，翻牌后恢复上限', () => {
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.maxRaiseSize = 50;
    e.seats = [makePlayer(0, 'A'), makePlayer(2, 'B'), makePlayer(4, 'C'), makePlayer(5, 'D')];
    e.startHand();
    assert.equal(e.currentSeat, 5);
    assert.equal(e.getLegalActions(5)?.minRaise, 20);
    assert.equal(e.getLegalActions(5)?.maxRaise, 60);
    assert.equal(e.applyAction(5, 'raise', 19).ok, false);
    assert.ok(e.applyAction(5, 'raise', 20).ok);
    assert.equal(e.currentSeat, 0);
    assert.ok(e.applyAction(0, 'call').ok);
    assert.equal(e.currentSeat, 2);
    assert.ok(e.applyAction(2, 'raise', 30).ok);
    assert.equal(e.currentSeat, 4);
    assert.ok(e.applyAction(4, 'all_in').ok);
    assert.equal(e.seats[2].bet, 60);
    assert.equal(e.seats[2].allIn, false);
    for (const [seat, callAmount] of [[5, 40], [0, 40], [2, 30]]) {
      assert.equal(e.currentSeat, seat);
      const legal = e.getLegalActions(seat)!;
      assert.equal(legal.raise, false);
      assert.equal(legal.allIn, false);
      assert.equal(legal.callAmount, callAmount);
      assert.ok(e.applyAction(seat, 'call').ok);
    }
    assert.equal(e.phase, 'flop');
    assert.equal(e.currentSeat, 2);
    assert.equal(e.pot, 240);
    assert.equal(e.getLegalActions(2)?.maxRaise, 50);
  });

  it('开放翻前加注后，短筹全下与旁池独立计算', () => {
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B'), makePlayer(2, 'C')];
    e.seats[0].chips = 15;
    e.startHand();
    assert.equal(e.getLegalActions(0)?.raise, false);
    assert.equal(e.getLegalActions(0)?.allIn, true);
    assert.ok(e.applyAction(0, 'all_in').ok);
    assert.ok(e.applyAction(1, 'raise', 30).ok);
    assert.ok(e.applyAction(2, 'call').ok);
    assert.equal(e.phase, 'flop');
    assert.deepEqual(e.computeSidePots(), [
      { amount: 45, eligibleSeats: [0, 1, 2] },
      { amount: 30, eligibleSeats: [1, 2] },
    ]);
  });

  it('只剩一人能行动时不能继续加注，欠盲注者仍可选择跟注', () => {
    const e = new PokerEngine();
    e.allowPreflopRaise = true;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B')];
    e.seats[1].chips = 9;
    e.startHand();
    const legal = e.getLegalActions(0)!;
    assert.equal(legal.fold, true);
    assert.equal(legal.callAmount, 4);
    assert.equal(legal.raise, false);
    assert.equal(legal.allIn, false);
    assert.ok(e.applyAction(0, 'call').ok);
    assert.equal(e.phase, 'hand_over');
    assert.equal(e.lastResult?.pot, 18);
  });

  it('唯一有余筹玩家已跟足盲注时自动结算并返还无人跟注部分', () => {
    const e = new PokerEngine();
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B')];
    e.seats[0].chips = 3;
    e.startHand();
    assert.equal(e.phase, 'hand_over');
    assert.equal(e.currentSeat, null);
    assert.equal(e.lastResult?.pot, 6);
    assert.equal(e.seats[0].chips + e.seats[1].chips, STARTING_CHIPS + 3);
  });

  it('all_in bets at most level + remaining street raise budget', () => {
    const e = new PokerEngine();
    e.maxRaiseSize = 50;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B')];
    e.startHand();
    const first = e.currentSeat!;
    e.applyAction(first, 'call');
    const bbSeat = e.currentSeat!;
    const before = e.seats.find((p) => p.seat === bbSeat)!.chips;
    const level = e.currentBetLevel();
    const r = e.applyAction(bbSeat, 'all_in');
    assert.equal(r.ok, true);
    const bb = e.seats.find((p) => p.seat === bbSeat)!;
    assert.equal(bb.bet, level + 50);
    assert.equal(bb.chips, before - 50);
    assert.equal(bb.allIn, false);
    assert.equal(bb.lastAction, 'all_in');
  });

  it('street raise budget is cumulative and shared (maxRaise)', () => {
    const e = new PokerEngine();
    e.maxRaiseSize = 200;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B'), makePlayer(2, 'C')];
    e.startHand();
    // preflop limp to flop with fresh street budget
    e.applyAction(e.currentSeat!, 'call');
    e.applyAction(e.currentSeat!, 'call');
    e.applyAction(e.currentSeat!, 'check');
    assert.equal(e.phase, 'flop');

    // flop: A bets +20 → remaining 180
    const first = e.currentSeat!;
    const L1 = e.getLegalActions(first)!;
    assert.equal(L1.raise, true);
    assert.equal(L1.maxRaise, 200);
    e.applyAction(first, 'raise', 20);

    const second = e.currentSeat!;
    const L2 = e.getLegalActions(second)!;
    assert.equal(L2.raise, true);
    assert.equal(L2.maxRaise, 20 + 180);
    e.applyAction(second, 'raise', 20 + 180);

    // budget exhausted → next player cannot raise / all-in-raise
    const third = e.currentSeat!;
    const L3 = e.getLegalActions(third)!;
    assert.equal(L3.raise, false);
    assert.equal(L3.allIn, false);
    assert.equal(L3.call, true);
  });

  it('after ALL IN and call, deals next street', () => {
    const e = new PokerEngine();
    e.maxRaiseSize = 200;
    e.seats = [makePlayer(0, 'A'), makePlayer(1, 'B')];
    e.startHand();
    const sb = e.currentSeat!;
    e.applyAction(sb, 'call');
    const bb = e.currentSeat!;
    e.applyAction(bb, 'all_in');
    assert.equal(e.currentSeat, sb);
    e.applyAction(sb, 'call');
    assert.equal(e.phase, 'flop');
    assert.equal(e.communityCards.length, 3);
  });

  for (const shortWins of [false, true]) {
    it(`refunds uncalled chips when the short stack ${shortWins ? 'wins' : 'loses'} at showdown`, (t) => {
      // 保持牌堆原顺序，先发 AK 和 QJ，公共牌为 98753，均为梅花。
      t.mock.method(Math, 'random', () => 0.99);
      const e = new PokerEngine();
      e.maxRaiseSize = 200;
      const rich = makePlayer(0, 'Rich');
      const poor = makePlayer(1, 'Poor');
      rich.chips = 1000;
      poor.chips = 60;
      e.seats = [rich, poor];
      e.startHand();
      if (shortWins) [rich.holeCards, poor.holeCards] = [poor.holeCards, rich.holeCards];
      e.applyAction(e.currentSeat!, 'call');
      e.applyAction(e.currentSeat!, 'check');
      assert.equal(e.phase, 'flop');

      if (e.currentSeat === poor.seat) e.applyAction(poor.seat, 'check');
      assert.equal(e.currentSeat, rich.seat);
      const legal = e.getLegalActions(rich.seat)!;
      assert.equal(legal.raise, true);
      assert.ok(legal.maxRaise > poor.chips);
      assert.ok(e.applyAction(rich.seat, 'raise', legal.maxRaise).ok);
      const shortLegal = e.getLegalActions(poor.seat)!;
      assert.equal(shortLegal.call, true);
      assert.equal(shortLegal.callAmount, poor.chips);
      assert.ok(e.applyAction(poor.seat, 'call').ok);

      assert.equal(e.phase, 'hand_over');
      assert.ok(e.lastResult);
      assert.equal(e.communityCards.length, 5);
      assert.equal(e.lastResult.pot, 120);
      assert.equal(poor.chips, shortWins ? 120 : 0);
      assert.equal(rich.chips, shortWins ? 940 : 1060);
    });
  }
});
