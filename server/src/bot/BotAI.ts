import type { Card, LegalActions, PlayerActionType } from '../protocol.js';
import type { SeatPlayer } from '../game/PokerEngine.js';
import { isDrawHeavy, roughStrength } from '../game/handEval.js';

export interface BotDecision {
  action: PlayerActionType;
  amount?: number;
  delayMs: number;
}

export function decideBotAction(
  player: SeatPlayer,
  community: Card[],
  legal: LegalActions,
  pot: number,
  bigBlind: number
): BotDecision {
  const strength = roughStrength(player.holeCards, community);
  const draw = isDrawHeavy(player.holeCards, community);
  const delayMs = 800 + Math.floor(Math.random() * 1200);
  const roll = Math.random();

  const toCall = legal.callAmount;
  const potOdds = toCall > 0 ? toCall / (pot + toCall) : 0;

  // Facing a bet
  if (!legal.check && (legal.call || legal.allIn)) {
    if (strength < 0.28 && !draw && roll < 0.7) {
      return { action: 'fold', delayMs };
    }
    if (strength > 0.72 && legal.raise && roll < 0.65) {
      const raiseTo = clampRaise(legal, pot, strength, bigBlind);
      return { action: 'raise', amount: raiseTo, delayMs };
    }
    if (strength > 0.55 || (draw && potOdds < 0.35) || roll < 0.15) {
      if (legal.call) return { action: 'call', delayMs };
      if (legal.allIn) return { action: 'all_in', delayMs };
    }
    if (strength < 0.4 && toCall > player.chips * 0.35) {
      return { action: 'fold', delayMs };
    }
    if (legal.call) return { action: 'call', delayMs };
    return { action: legal.allIn ? 'all_in' : 'fold', delayMs };
  }

  // Can check
  if (legal.check) {
    if (strength > 0.68 && legal.raise && roll < 0.55) {
      return {
        action: 'raise',
        amount: clampRaise(legal, pot, strength, bigBlind),
        delayMs,
      };
    }
    if (strength > 0.45 && legal.raise && roll < 0.2) {
      return {
        action: 'raise',
        amount: clampRaise(legal, pot, strength * 0.8, bigBlind),
        delayMs,
      };
    }
    // occasional bluff
    if (strength < 0.35 && legal.raise && roll < 0.08) {
      return {
        action: 'raise',
        amount: Math.min(legal.maxRaise, legal.minRaise),
        delayMs,
      };
    }
    return { action: 'check', delayMs };
  }

  if (legal.allIn) return { action: 'all_in', delayMs };
  return { action: 'fold', delayMs };
}

function clampRaise(
  legal: LegalActions,
  pot: number,
  strength: number,
  bigBlind: number
): number {
  const sizing = strength > 0.8 ? 0.75 : strength > 0.6 ? 0.55 : 0.4;
  let target = Math.floor(legal.minRaise + pot * sizing);
  target = Math.max(legal.minRaise, target);
  target = Math.min(legal.maxRaise, target);
  // round to big blind
  target = Math.round(target / bigBlind) * bigBlind;
  target = Math.max(legal.minRaise, Math.min(legal.maxRaise, target));
  return target;
}
