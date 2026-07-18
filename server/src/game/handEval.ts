import type { Card, Rank } from '../protocol.js';
import { rankValue } from './cards.js';

export type HandCategory =
  | 'high_card'
  | 'one_pair'
  | 'two_pair'
  | 'three_of_a_kind'
  | 'straight'
  | 'flush'
  | 'full_house'
  | 'four_of_a_kind'
  | 'straight_flush'
  | 'royal_flush';

const CATEGORY_RANK: Record<HandCategory, number> = {
  high_card: 0,
  one_pair: 1,
  two_pair: 2,
  three_of_a_kind: 3,
  straight: 4,
  flush: 5,
  full_house: 6,
  four_of_a_kind: 7,
  straight_flush: 8,
  royal_flush: 9,
};

export const HAND_LABELS: Record<HandCategory, string> = {
  high_card: '高牌',
  one_pair: '一对',
  two_pair: '两对',
  three_of_a_kind: '三条',
  straight: '顺子',
  flush: '同花',
  full_house: '葫芦',
  four_of_a_kind: '四条',
  straight_flush: '同花顺',
  royal_flush: '皇家同花顺',
};

export interface EvaluatedHand {
  category: HandCategory;
  /** Comparable score: higher is better. [category, kicker...] */
  score: number[];
  label: string;
  bestFive: Card[];
}

function combinations<T>(items: T[], k: number): T[][] {
  const result: T[][] = [];
  const n = items.length;
  const idxs = Array.from({ length: k }, (_, i) => i);
  while (true) {
    result.push(idxs.map((i) => items[i]));
    let i = k - 1;
    while (i >= 0 && idxs[i] === n - k + i) i--;
    if (i < 0) break;
    idxs[i]++;
    for (let j = i + 1; j < k; j++) idxs[j] = idxs[j - 1] + 1;
  }
  return result;
}

function straightHigh(values: number[]): number | null {
  const uniq = [...new Set(values)].sort((a, b) => b - a);
  // Ace-low straight: A,2,3,4,5
  if (uniq.includes(14)) {
    const wheel = [14, 5, 4, 3, 2];
    if (wheel.every((v) => uniq.includes(v))) return 5;
  }
  for (let i = 0; i <= uniq.length - 5; i++) {
    let ok = true;
    for (let j = 0; j < 4; j++) {
      if (uniq[i + j] - 1 !== uniq[i + j + 1]) {
        ok = false;
        break;
      }
    }
    if (ok) return uniq[i];
  }
  return null;
}

function evaluateFive(cards: Card[]): EvaluatedHand {
  const values = cards.map((c) => rankValue(c.rank)).sort((a, b) => b - a);
  const suits = cards.map((c) => c.suit);
  const isFlush = suits.every((s) => s === suits[0]);
  const sHigh = straightHigh(values);

  const counts = new Map<number, number>();
  for (const v of values) counts.set(v, (counts.get(v) ?? 0) + 1);
  const byCount = [...counts.entries()].sort((a, b) => {
    if (b[1] !== a[1]) return b[1] - a[1];
    return b[0] - a[0];
  });

  let category: HandCategory;
  let score: number[];

  if (isFlush && sHigh !== null) {
    category = sHigh === 14 ? 'royal_flush' : 'straight_flush';
    score = [CATEGORY_RANK[category], sHigh];
  } else if (byCount[0][1] === 4) {
    category = 'four_of_a_kind';
    const quad = byCount[0][0];
    const kicker = byCount.find((x) => x[0] !== quad)![0];
    score = [CATEGORY_RANK[category], quad, kicker];
  } else if (byCount[0][1] === 3 && byCount[1]?.[1] === 2) {
    category = 'full_house';
    score = [CATEGORY_RANK[category], byCount[0][0], byCount[1][0]];
  } else if (isFlush) {
    category = 'flush';
    score = [CATEGORY_RANK[category], ...values];
  } else if (sHigh !== null) {
    category = 'straight';
    score = [CATEGORY_RANK[category], sHigh];
  } else if (byCount[0][1] === 3) {
    category = 'three_of_a_kind';
    const trip = byCount[0][0];
    const kickers = byCount.filter((x) => x[0] !== trip).map((x) => x[0]);
    score = [CATEGORY_RANK[category], trip, ...kickers];
  } else if (byCount[0][1] === 2 && byCount[1]?.[1] === 2) {
    category = 'two_pair';
    const high = Math.max(byCount[0][0], byCount[1][0]);
    const low = Math.min(byCount[0][0], byCount[1][0]);
    const kicker = byCount.find((x) => x[1] === 1)![0];
    score = [CATEGORY_RANK[category], high, low, kicker];
  } else if (byCount[0][1] === 2) {
    category = 'one_pair';
    const pair = byCount[0][0];
    const kickers = byCount.filter((x) => x[0] !== pair).map((x) => x[0]);
    score = [CATEGORY_RANK[category], pair, ...kickers];
  } else {
    category = 'high_card';
    score = [CATEGORY_RANK[category], ...values];
  }

  return {
    category,
    score,
    label: HAND_LABELS[category],
    bestFive: cards,
  };
}

export function compareScores(a: number[], b: number[]): number {
  const len = Math.max(a.length, b.length);
  for (let i = 0; i < len; i++) {
    const av = a[i] ?? 0;
    const bv = b[i] ?? 0;
    if (av !== bv) return av - bv;
  }
  return 0;
}

/** Best 5-card hand from 5–7 cards (Texas Hold'em). */
export function evaluateBestHand(cards: Card[]): EvaluatedHand {
  if (cards.length < 5) {
    throw new Error('Need at least 5 cards');
  }
  if (cards.length === 5) return evaluateFive(cards);

  let best: EvaluatedHand | null = null;
  for (const five of combinations(cards, 5)) {
    const ev = evaluateFive(five);
    if (!best || compareScores(ev.score, best.score) > 0) {
      best = ev;
    }
  }
  return best!;
}

/** Rough preflop / postflop strength 0–1 for bot decisions. */
export function roughStrength(hole: Card[], community: Card[]): number {
  if (community.length < 3) {
    const [a, b] = hole.map((c) => rankValue(c.rank)).sort((x, y) => y - x);
    const suited = hole[0].suit === hole[1].suit;
    let s = (a + b) / 28;
    if (a === b) s = 0.55 + a / 40;
    if (suited) s += 0.05;
    if (Math.abs(a - b) === 1) s += 0.03;
    return Math.min(0.95, s);
  }
  const ev = evaluateBestHand([...hole, ...community]);
  const base = CATEGORY_RANK[ev.category] / 9;
  const kicker = (ev.score[1] ?? 0) / 14;
  return Math.min(0.99, base * 0.75 + kicker * 0.25 + 0.05);
}

export function isDrawHeavy(hole: Card[], community: Card[]): boolean {
  if (community.length < 3 || community.length > 4) return false;
  const all = [...hole, ...community];
  const suitCounts = new Map<string, number>();
  for (const c of all) suitCounts.set(c.suit, (suitCounts.get(c.suit) ?? 0) + 1);
  if ([...suitCounts.values()].some((n) => n >= 4)) return true;
  const vals = [...new Set(all.map((c) => rankValue(c.rank)))].sort((a, b) => a - b);
  // simple open-ended straight draw check
  for (let i = 0; i < vals.length - 3; i++) {
    const slice = vals.slice(i, i + 4);
    if (slice[3] - slice[0] === 3) return true;
  }
  return false;
}

export function rankFromChar(r: Rank): Rank {
  return r;
}
