import type { Card, LegalActions, PlayerActionType } from '../protocol.js';
import type { SeatPlayer } from '../game/PokerEngine.js';
import { isDrawHeavy, evaluateBestHand, roughStrength } from '../game/handEval.js';

export interface BotDecision {
  action: PlayerActionType;
  amount?: number;
  delayMs: number;
}

// Public nicknames identify tendencies, never cards or predetermined results.
// Only the bot's own cards, the board and public bets enter the decision.
const profiles = {
  资本家: { value: .66, aggression: .67, bluff: .05, patience: .52, sizing: .65 },
  土豪:   { value: .43, aggression: .78, bluff: .15, patience: .20, sizing: .88 },
  庄家:   { value: .54, aggression: .57, bluff: .08, patience: .38, sizing: .56 },
  投资人: { value: .68, aggression: .47, bluff: .02, patience: .65, sizing: .42 },
  大亨:   { value: .52, aggression: .60, bluff: .25, patience: .33, sizing: .72 },
};

function madeStrength(hole: Card[], board: Card[]): number {
  if (board.length < 3) return roughStrength(hole, board);
  const shown = evaluateBestHand([...board, ...hole]);
  const [kind, high] = shown.score;
  // A pair on the board alone is not a reason to build a large pot.
  const boardPair = kind === 1 && !hole.some(c => '23456789TJQKA'.indexOf(c.rank) + 2 === high);
  const base = boardPair ? .14 : [.06, .26, .54, .67, .76, .80, .86, .92, .97, 1][kind];
  return Math.min(1, base + high / 82);
}

export function decideBotAction(
  player: SeatPlayer,
  community: Card[],
  legal: LegalActions,
  pot: number,
  bigBlind: number,
  random: () => number = Math.random
): BotDecision {
  const style = Object.prototype.hasOwnProperty.call(profiles, player.name)
    ? profiles[player.name as keyof typeof profiles] : profiles.庄家;
  const strength = madeStrength(player.holeCards, community);
  const draw = isDrawHeavy(player.holeCards, community);
  const delayMs = 650 + Math.floor(random() * 1150);
  const cost = legal.callAmount;
  const odds = cost / Math.max(1, pot + cost);
  const roll = random();
  const expensive = cost > player.chips / 3 || odds > .32;
  const value = strength >= style.value;
  const bluffRate = style.bluff * (draw ? 1.5 : 1) * (legal.check ? 1 : .35);
  const raising = value ? roll < style.aggression : !expensive && roll < bluffRate;
  if (raising && legal.raise) {
    const level = player.bet + cost;
    const raise = Math.round((pot + cost) * style.sizing / bigBlind) * bigBlind;
    const amount = Math.max(legal.minRaise, Math.min(legal.maxRaise, level + raise));
    // Avoid a bluff that commits the entire stack.
    if (value || amount - player.bet < player.chips) return {action: 'raise', amount, delayMs};
  }
  if (legal.check) return {action: 'check', delayMs};
  if (legal.call) {
    const threshold = style.patience * (.52 + odds) + (expensive ? .15 : 0);
    const canDraw = draw && odds <= .25 && !expensive;
    if (!legal.fold || strength >= threshold || canDraw || roll < style.bluff * .5) {
      return {action: 'call', delayMs};
    }
  }
  return {action: legal.fold ? 'fold' : 'all_in', delayMs};
}
