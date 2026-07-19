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
    assert.ok(utg.allIn === false || utg.callAmount < e.seats[0].chips);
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

  it('raise vs short stack: short calls all chips, uncalled refunded, runout showdown', () => {
    const e = new PokerEngine();
    e.maxRaiseSize = 200;
    const rich = makePlayer(0, 'Rich');
    const poor = makePlayer(1, 'Poor');
    rich.chips = 1000;
    poor.chips = 60;
    e.seats = [rich, poor];
    e.startHand();
    e.applyAction(e.currentSeat!, 'call');
    e.applyAction(e.currentSeat!, 'check');
    assert.equal(e.phase, 'flop');

    const richSeat = e.seats.find((p) => p.name === 'Rich')!.seat;
    const poorSeat = e.seats.find((p) => p.name === 'Poor')!.seat;

    if (e.currentSeat === poorSeat) {
      e.applyAction(poorSeat, 'check');
    }
    assert.equal(e.currentSeat, richSeat);
    const legal = e.getLegalActions(richSeat)!;
    assert.equal(legal.raise, true);
    const raiseTo = legal.maxRaise;
    const richChipsBefore = e.seats.find((p) => p.seat === richSeat)!.chips;
    e.applyAction(richSeat, 'raise', raiseTo);

    const poorChips = e.seats.find((p) => p.seat === poorSeat)!.chips;
    const shortLegal = e.getLegalActions(poorSeat)!;
    assert.equal(shortLegal.call, true);
    assert.equal(shortLegal.callAmount, poorChips);
    e.applyAction(poorSeat, 'call');

    assert.equal(e.phase, 'hand_over');
    assert.ok(e.lastResult);
    assert.equal(e.communityCards.length, 5);

    const richP = e.seats.find((p) => p.name === 'Rich')!;
    const poorP = e.seats.find((p) => p.name === 'Poor')!;
    assert.equal(poorP.chips, 0);
    assert.ok(richP.chips >= richChipsBefore - poorChips - 1);
    void raiseTo;
  });
});
