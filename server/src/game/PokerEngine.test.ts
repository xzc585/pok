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
