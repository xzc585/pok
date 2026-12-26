import type {
  Card,
  GamePhase,
  HandAction,
  HandResultPayload,
  LegalActions,
  PlayerActionType,
  SidePotInfo,
} from '../protocol.js';
import {
  DEFAULT_BIG_BLIND,
  DEFAULT_MAX_RAISE,
  DEFAULT_STARTING_CHIPS,
  MAX_SEATS,
} from '../protocol.js';
import { createDeck, shuffle } from './cards.js';
import { compareScores, evaluateBestHand, HAND_LABELS } from './handEval.js';

export const STARTING_CHIPS = DEFAULT_STARTING_CHIPS;
export const SMALL_BLIND = Math.floor(DEFAULT_BIG_BLIND / 2);
export const BIG_BLIND = DEFAULT_BIG_BLIND;
export { MAX_SEATS };

// 超高上限、低盲注的自定义桌可能连续加注数万次。限制单桌内存和结算包大小。
const MAX_REPLAY_ACTIONS = 512;

export interface SeatPlayer {
  seat: number;
  id: string;
  name: string;
  avatarId: number;
  avatarUrl: string | null;
  reconnectToken: string;
  isBot: boolean;
  chips: number;
  bet: number;
  totalBet: number;
  folded: boolean;
  allIn: boolean;
  holeCards: Card[];
  connected: boolean;
  lastAction: PlayerActionType | 'blind' | null;
}

export interface EngineSnapshot {
  phase: GamePhase;
  communityCards: Card[];
  pot: number;
  sidePots: SidePotInfo[];
  seats: SeatPlayer[];
  currentSeat: number | null;
  dealerSeat: number | null;
  handNumber: number;
  smallBlind: number;
  bigBlind: number;
}

export class PokerEngine {
  phase: GamePhase = 'waiting';
  communityCards: Card[] = [];
  seats: SeatPlayer[] = [];
  currentSeat: number | null = null;
  dealerSeat: number | null = null;
  handNumber = 0;
  smallBlind = SMALL_BLIND;
  bigBlind = BIG_BLIND;
  /**
   * 本街累计加注上限（全桌共享）。
   * 例如 maxRaise=200：A 加 +20 后，本街剩余预算 180；预算耗尽后只能跟/弃/过。
   */
  maxRaiseSize = DEFAULT_MAX_RAISE;
  allowPreflopRaise = false;
  private deck: Card[] = [];
  private minRaiseTo = 0;
  private lastAggressorSeat: number | null = null;
  private actedThisRound = new Set<number>();
  /** 默认房规下翻前仅大盲可加注。 */
  private bbSeat: number | null = null;
  /** 本街已消耗的加注额度（相对本街起始注额的累计加码） */
  private streetRaiseUsed = 0;
  private handActions?: HandAction[];

  get pot(): number {
    return this.seats.reduce((s, p) => s + p.totalBet, 0) + this.committedSide;
  }

  /** Chips already moved into side pots mid-hand (we keep totalBet until showdown). */
  private committedSide = 0;

  activePlayers(): SeatPlayer[] {
    return this.seats.filter((p) => p.chips > 0 || p.bet > 0 || p.totalBet > 0 || (!p.folded && p.allIn));
  }

  playersInHand(): SeatPlayer[] {
    return this.seats.filter((p) => !p.folded && (p.chips > 0 || p.allIn || p.bet > 0 || p.totalBet > 0));
  }

  canStart(): boolean {
    const alive = this.seats.filter((p) => p.chips > 0);
    return this.phase === 'waiting' || this.phase === 'hand_over'
      ? alive.length >= 2
      : false;
  }

  startHand(): void {
    this.lastResult = null;
    this.handActions = [];
    const withChips = this.seats.filter((p) => p.chips > 0);
    if (withChips.length < 2) {
      this.phase = 'waiting';
      return;
    }

    this.handNumber += 1;
    this.communityCards = [];
    this.committedSide = 0;
    this.actedThisRound.clear();
    this.lastAggressorSeat = null;
    this.deck = shuffle(createDeck());

    for (const p of this.seats) {
      p.bet = 0;
      p.totalBet = 0;
      p.folded = p.chips <= 0;
      p.allIn = false;
      p.holeCards = [];
      p.lastAction = null;
    }

    // Advance dealer among players with chips
    if (this.dealerSeat === null) {
      this.dealerSeat = withChips[0].seat;
    } else {
      this.dealerSeat = this.nextOccupiedSeat(this.dealerSeat, true);
    }

    const sbSeat =
      withChips.length === 2
        ? this.dealerSeat
        : this.nextOccupiedSeat(this.dealerSeat!, true);
    const bbSeat = this.nextOccupiedSeat(sbSeat, true);

    for (const p of withChips) {
      p.holeCards = [this.deck.pop()!, this.deck.pop()!];
      p.folded = false;
    }

    this.phase = 'preflop';
    this.postBlind(sbSeat, this.smallBlind, true);
    this.postBlind(bbSeat, this.bigBlind, false);

    this.bbSeat = bbSeat;
    this.minRaiseTo = this.bigBlind * 2;
    this.streetRaiseUsed = 0;
    this.currentSeat = this.nextActor(bbSeat);
    this.lastAggressorSeat = bbSeat;

    // 双方可能仅下盲注就已全下。无人需要跟注时直接发完公共牌并结算。
    if (this.bettingRoundComplete()) this.endBettingRound();
  }

  /** 本街剩余可加注预算（全桌共享） */
  private remainingRaiseBudget(): number {
    return Math.max(0, this.maxRaiseSize - this.streetRaiseUsed);
  }

  private canRaiseThisStreet(seat: number): boolean {
    if (this.remainingRaiseBudget() <= 0) return false;
    if (this.phase === 'preflop' && !this.allowPreflopRaise && seat !== this.bbSeat) {
      return false;
    }
    // 其余玩家都已弃牌或全下时，没有人还能跟注。
    return this.seats.some((p) => p.seat !== seat && !p.folded && !p.allIn && p.chips > 0);
  }

  /** 记录本街加注消耗（level 升高了多少） */
  private consumeStreetRaise(fromLevel: number, toLevel: number): void {
    const inc = Math.max(0, toLevel - fromLevel);
    if (inc <= 0) return;
    this.streetRaiseUsed = Math.min(
      this.maxRaiseSize,
      this.streetRaiseUsed + inc
    );
  }

  /** 全下目标注额：不超过「当前注额 + 本街剩余加注预算」，筹码不够则梭光 */
  private allInTarget(p: SeatPlayer, level: number): number {
    const capped = level + this.remainingRaiseBudget();
    return Math.min(p.bet + p.chips, Math.max(level, capped));
  }

  private postBlind(seat: number, amount: number, isSb: boolean): void {
    const p = this.seatAt(seat);
    if (!p) return;
    const pay = Math.min(amount, p.chips);
    p.chips -= pay;
    p.bet += pay;
    p.totalBet += pay;
    p.lastAction = 'blind';
    if (p.chips === 0) p.allIn = true;
    this.recordAction(p, isSb ? 'small_blind' : 'big_blind', pay, 'system');
  }

  private recordAction(
    p: SeatPlayer,
    action: HandAction['action'],
    paid: number,
    source: HandAction['source'],
  ): void {
    if (!this.handActions) return;
    if (this.handActions.length >= MAX_REPLAY_ACTIONS) {
      // 结算与发牌继续，不把部分记录当作完整复盘。
      this.handActions = undefined;
      return;
    }
    const phase = this.phase;
    if (phase === 'waiting' || phase === 'hand_over' || phase === 'showdown') return;
    this.handActions.push({
      phase, seat: p.seat, name: p.name, action, paid, to: p.bet, pot: this.pot, source,
    });
  }

  private seatAt(seat: number): SeatPlayer | undefined {
    return this.seats.find((p) => p.seat === seat);
  }

  private nextOccupiedSeat(from: number, requireChips: boolean): number {
    for (let i = 1; i <= MAX_SEATS; i++) {
      const s = (from + i) % MAX_SEATS;
      const p = this.seatAt(s);
      if (!p) continue;
      if (requireChips && p.chips <= 0 && !p.allIn && p.bet === 0 && p.totalBet === 0) {
        // for dealer/blinds before dealing we only want chips > 0
        if (p.chips <= 0) continue;
      }
      if (requireChips && p.chips <= 0) continue;
      return s;
    }
    return from;
  }

  private nextActor(from: number): number | null {
    for (let i = 1; i <= MAX_SEATS; i++) {
      const s = (from + i) % MAX_SEATS;
      const p = this.seatAt(s);
      if (!p || p.folded || p.allIn || p.chips <= 0) continue;
      return s;
    }
    return null;
  }

  currentBetLevel(): number {
    return Math.max(0, ...this.seats.map((p) => p.bet));
  }

  getLegalActions(seat: number): LegalActions | null {
    if (this.currentSeat !== seat) return null;
    if (
      this.phase === 'waiting' ||
      this.phase === 'showdown' ||
      this.phase === 'hand_over'
    ) {
      return null;
    }
    const p = this.seatAt(seat);
    if (!p || p.folded || p.allIn) return null;

    const level = this.currentBetLevel();
    const toCall = level - p.bet;
    // 翻前有人下注时不能过牌；大盲未加注时可过。翻后自由过牌。
    const canCheck = toCall === 0;
    const canCall = toCall > 0 && p.chips > 0;
    // 筹码不够跟满时，callAmount=剩余筹码（短码跟注 → 边池）
    const callAmount = Math.min(toCall, p.chips);

    const minRaiseTo = Math.max(this.minRaiseTo, level + this.bigBlind);
    const stackRaiseTo = p.bet + p.chips;
    const remaining = this.remainingRaiseBudget();
    const cappedRaiseTo = Math.min(stackRaiseTo, level + remaining);
    const raiseAllowedHere = this.canRaiseThisStreet(seat);
    // 预算不足一整跳时，仍允许加到预算耗尽（类似短码全下加注）
    const canRaise =
      raiseAllowedHere &&
      remaining > 0 &&
      cappedRaiseTo > level &&
      p.chips > toCall &&
      (cappedRaiseTo >= minRaiseTo || cappedRaiseTo === level + remaining);

    // ALL IN = 加到「当前注额 + 本街剩余预算」（筹码不够则梭光）
    const allInTarget = this.allInTarget(p, level);
    const canAllIn =
      raiseAllowedHere &&
      p.chips > 0 &&
      allInTarget > level &&
      (p.chips > toCall || toCall === 0);

    return {
      fold: true,
      check: canCheck,
      // 短码也可点「跟注」，会押上全部剩余并进入边池
      call: canCall && callAmount > 0,
      callAmount,
      raise: canRaise,
      minRaise: Math.min(minRaiseTo, cappedRaiseTo),
      maxRaise: cappedRaiseTo,
      allIn: canAllIn,
    };
  }

  /** 主动离席可在他人的回合弃牌，但不能替其推进到下一位。 */
  foldOnLeave(seat: number): void {
    const player = this.seatAt(seat);
    if (!player || player.folded || player.allIn || this.currentSeat === null) return;
    player.folded = true;
    player.lastAction = 'fold';
    this.recordAction(player, 'fold', 0, 'leave');
    this.advanceAfterAction(seat);
  }

  applyAction(
    seat: number,
    action: PlayerActionType,
    amount?: number,
    source?: 'player' | 'timeout' | 'bot' | 'leave',
  ): { ok: true } | { ok: false; error: string } {
    const legal = this.getLegalActions(seat);
    if (!legal) return { ok: false, error: '现在不是你的行动' };
    const p = this.seatAt(seat)!;
    const level = this.currentBetLevel();
    const before = p.bet;

    switch (action) {
      case 'fold': {
        if (!legal.fold && !legal.check) {
          // allow fold always when facing bet; if check available, fold still ok
        }
        p.folded = true;
        p.lastAction = 'fold';
        break;
      }
      case 'check': {
        if (!legal.check) return { ok: false, error: '不能过牌' };
        p.lastAction = 'check';
        break;
      }
      case 'call': {
        if (!legal.call) {
          return { ok: false, error: '不能跟注' };
        }
        // 够跟则跟满；不够则梭光剩余（短码，本街注额可低于当前最大注 → 边池）
        const pay = Math.min(level - p.bet, p.chips);
        p.chips -= pay;
        p.bet += pay;
        p.totalBet += pay;
        if (p.chips === 0) {
          p.allIn = true;
          p.lastAction = 'all_in';
        } else {
          p.lastAction = 'call';
        }
        break;
      }
      case 'raise': {
        if (!legal.raise) return { ok: false, error: '不能加注' };
        const raiseTo = amount === undefined ? legal.minRaise : amount;
        if (!Number.isSafeInteger(raiseTo)) return { ok: false, error: '加注额应为整数' };
        if (raiseTo < legal.minRaise && raiseTo < legal.maxRaise) {
          return { ok: false, error: `加注至少到 ${legal.minRaise}` };
        }
        const target = Math.min(raiseTo, legal.maxRaise);
        if (target <= level) return { ok: false, error: '加注额无效' };
        const pay = target - p.bet;
        if (pay > p.chips) return { ok: false, error: '筹码不足' };
        const raiseSize = target - level;
        p.chips -= pay;
        p.bet = target;
        p.totalBet += pay;
        this.consumeStreetRaise(level, target);
        this.minRaiseTo = level + Math.max(raiseSize, this.bigBlind);
        this.lastAggressorSeat = seat;
        this.actedThisRound.clear();
        if (p.chips === 0) {
          p.allIn = true;
          p.lastAction = 'all_in';
        } else {
          p.lastAction = 'raise';
        }
        break;
      }
      case 'all_in': {
        // ALL IN = 加到「当前注额 + 本街剩余预算」，不是无条件梭光全部筹码
        if (!legal.allIn) return { ok: false, error: '不能 ALL IN' };
        const target = this.allInTarget(p, level);
        const pay = target - p.bet;
        if (pay <= 0) return { ok: false, error: '没有筹码' };
        if (pay > p.chips) return { ok: false, error: '筹码不足' };
        if (target > level && !this.canRaiseThisStreet(seat)) {
          return {
            ok: false,
            error:
              this.remainingRaiseBudget() <= 0
                ? '本街加注额度已用完，只能跟注或弃牌'
                : '翻前中间位不能加注，只能跟注或弃牌',
          };
        }
        p.chips -= pay;
        p.bet = target;
        p.totalBet += pay;
        p.lastAction = 'all_in';
        // 只有筹码打光才标记真正 allIn（后续街不再行动）；加满上限后还有筹码则下一条街还可行动
        if (p.chips === 0) p.allIn = true;
        if (target > level) {
          const raiseSize = target - level;
          this.consumeStreetRaise(level, target);
          if (raiseSize >= this.bigBlind || target >= this.minRaiseTo) {
            this.minRaiseTo = level + Math.max(raiseSize, this.bigBlind);
            this.lastAggressorSeat = seat;
            this.actedThisRound.clear();
          }
        }
        break;
      }
      default:
        return { ok: false, error: '未知动作' };
    }

    // 先记最后一次有效动作，再推进牌局。换轮会清零下注，结算会清零底池。
    const actual = p.allIn ? 'all_in'
      : action === 'all_in' || (action === 'raise' && !this.remainingRaiseBudget()) ? 'cap'
      : action;
    this.recordAction(p, actual, p.bet - before, source ?? (p.isBot ? 'bot' : 'player'));
    this.actedThisRound.add(seat);
    return this.advanceAfterAction(seat);
  }

  private advanceAfterAction(actingSeat: number): { ok: true } | { ok: false; error: string } {
    const inHand = this.seats.filter((p) => !p.folded);
    if (inHand.length === 1) {
      this.returnUncalledBets();
      this.awardFoldWin(inHand[0]);
      return { ok: true };
    }

    if (this.bettingRoundComplete()) {
      this.endBettingRound();
    } else if (this.currentSeat === actingSeat) {
      const next = this.nextActor(actingSeat);
      this.currentSeat = next;
      if (next === null) {
        this.endBettingRound();
      }
    }
    return { ok: true };
  }

  private bettingRoundComplete(): boolean {
    const active = this.seats.filter((p) => !p.folded && !p.allIn && p.chips > 0);
    if (active.length === 0) return true;

    const level = this.currentBetLevel();
    // 只剩一人可以行动时，若仍欠跟注则保留其跟注或弃牌的选择。
    if (active.length === 1) return active[0].bet === level;
    for (const p of active) {
      if (p.bet !== level) return false;
      if (!this.actedThisRound.has(p.seat)) return false;
    }
    return true;
  }

  private endBettingRound(): void {
    // 无人跟满的超额下注退回（例如你加到 200，对手只剩 50 跟进）
    this.returnUncalledBets();

    for (const p of this.seats) {
      p.bet = 0;
      if (!p.folded) p.lastAction = p.lastAction === 'fold' ? 'fold' : null;
    }
    this.actedThisRound.clear();
    this.minRaiseTo = this.bigBlind * 2;
    this.streetRaiseUsed = 0;
    this.currentSeat = null;

    const stillIn = this.seats.filter((p) => !p.folded);
    const canBet = stillIn.filter((p) => !p.allIn && p.chips > 0);

    if (stillIn.length === 1) {
      this.awardFoldWin(stillIn[0]);
      return;
    }

    // 发下一张/下一组公共牌；若已无人可互加注则直接发完比牌
    if (this.phase === 'preflop') {
      this.dealCommunity(3);
      this.phase = 'flop';
    } else if (this.phase === 'flop') {
      this.dealCommunity(1);
      this.phase = 'turn';
    } else if (this.phase === 'turn') {
      this.dealCommunity(1);
      this.phase = 'river';
    } else if (this.phase === 'river') {
      this.showdown();
      return;
    }

    if (canBet.length <= 1) {
      // 最多只剩一人还能下注（其余弃牌或真·筹码打光）→ 发完公共牌直接摊牌
      while (this.communityCards.length < 5) {
        this.dealCommunity(1);
      }
      this.phase = 'river';
      this.showdown();
      return;
    }

    const first = this.nextActor(this.dealerSeat!);
    this.currentSeat = first;
    this.lastAggressorSeat = null;
  }

  /** 弃牌者的筹码仍在底池中，已经跟上的部分也计入次高注。 */
  private returnUncalledBets(): void {
    const [top, second] = [...this.seats].sort((a, b) => b.bet - a.bet);
    const secondBet = second?.bet ?? 0;
    if (!top || top.folded || top.bet <= secondBet) return;
    const refund = top.bet - secondBet;
    top.chips += refund;
    top.bet -= refund;
    top.totalBet -= refund;
    if (top.chips > 0) top.allIn = false;
    this.recordAction(top, 'refund', refund, 'system');
  }

  private dealCommunity(n: number): void {
    // burn
    this.deck.pop();
    for (let i = 0; i < n; i++) {
      this.communityCards.push(this.deck.pop()!);
    }
  }

  private awardFoldWin(winner: SeatPlayer): void {
    // 提前结束也发完 5 张公共牌，方便围观/复盘
    while (this.communityCards.length < 5 && this.deck.length >= 2) {
      this.dealCommunity(1);
    }
    const pot = this.seats.reduce((s, p) => s + p.totalBet, 0);
    winner.chips += pot;
    for (const p of this.seats) {
      p.totalBet = 0;
      p.bet = 0;
    }
    this.phase = 'hand_over';
    this.currentSeat = null;
    this.lastResult = {
      roomCode: '',
      handNumber: this.handNumber,
      actions: this.handActions,
      winners: [
        {
          potIndex: 0,
          seat: winner.seat,
          name: winner.name,
          amount: pot,
          handRank: '对手弃牌',
          holeCards: winner.holeCards,
        },
      ],
      communityCards: [...this.communityCards],
      pot,
    };
  }

  lastResult: HandResultPayload | null = null;

  private showdown(): void {
    this.phase = 'showdown';
    this.currentSeat = null;
    const pots = this.computeSidePots();
    const winners: HandResultPayload['winners'] = [];

    for (const [potIndex, pot] of pots.entries()) {
      const eligible = pot.eligibleSeats
        .map((s) => this.seatAt(s)!)
        .filter((p) => p && !p.folded);
      if (eligible.length === 0) continue;

      let bestScore: number[] | null = null;
      let bestPlayers: SeatPlayer[] = [];
      for (const p of eligible) {
        const ev = evaluateBestHand([...p.holeCards, ...this.communityCards]);
        if (!bestScore || compareScores(ev.score, bestScore) > 0) {
          bestScore = ev.score;
          bestPlayers = [p];
        } else if (compareScores(ev.score, bestScore) === 0) {
          bestPlayers.push(p);
        }
      }

      const share = Math.floor(pot.amount / bestPlayers.length);
      let remainder = pot.amount - share * bestPlayers.length;
      for (const p of bestPlayers) {
        let amt = share;
        if (remainder > 0) {
          amt += 1;
          remainder -= 1;
        }
        p.chips += amt;
        const ev = evaluateBestHand([...p.holeCards, ...this.communityCards]);
        winners.push({
          potIndex,
          seat: p.seat,
          name: p.name,
          amount: amt,
          handRank: HAND_LABELS[ev.category],
          holeCards: p.holeCards,
        });
      }
    }

    for (const p of this.seats) {
      p.totalBet = 0;
      p.bet = 0;
    }

    const totalPot = pots.reduce((s, p) => s + p.amount, 0);
    this.lastResult = {
      roomCode: '',
      handNumber: this.handNumber,
      actions: this.handActions,
      winners,
      communityCards: [...this.communityCards],
      pot: totalPot,
    };
    this.phase = 'hand_over';
  }

  computeSidePots(): SidePotInfo[] {
    const contrib = this.seats
      .map((p) => ({ seat: p.seat, amount: p.totalBet, folded: p.folded }))
      .filter((c) => c.amount > 0);

    if (contrib.length === 0) return [];

    const levels = [...new Set(contrib.map((c) => c.amount))].sort((a, b) => a - b);
    const pots: SidePotInfo[] = [];
    let prev = 0;

    for (const level of levels) {
      const layerPlayers = contrib.filter((c) => c.amount >= level);
      const amount = (level - prev) * layerPlayers.length;
      if (amount > 0) {
        pots.push({
          amount,
          eligibleSeats: layerPlayers.filter((c) => !c.folded).map((c) => c.seat),
        });
      }
      prev = level;
    }

    // Merge empty-eligible into previous (folded-only layers go to next eligible)
    const merged: SidePotInfo[] = [];
    for (const pot of pots) {
      if (pot.eligibleSeats.length === 0) {
        if (merged.length > 0) {
          merged[merged.length - 1].amount += pot.amount;
        }
        continue;
      }
      const last = merged[merged.length - 1];
      if (
        last &&
        last.eligibleSeats.length === pot.eligibleSeats.length &&
        last.eligibleSeats.every((s, i) => s === pot.eligibleSeats[i])
      ) {
        last.amount += pot.amount;
      } else {
        merged.push({ ...pot, eligibleSeats: [...pot.eligibleSeats] });
      }
    }
    return merged;
  }

  snapshot(): EngineSnapshot {
    return {
      phase: this.phase,
      communityCards: [...this.communityCards],
      pot: this.seats.reduce((s, p) => s + p.totalBet, 0),
      sidePots: this.phase === 'hand_over' ? [] : this.computeSidePots(),
      seats: this.seats,
      currentSeat: this.currentSeat,
      dealerSeat: this.dealerSeat,
      handNumber: this.handNumber,
      smallBlind: this.smallBlind,
      bigBlind: this.bigBlind,
    };
  }
}
