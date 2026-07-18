import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { compareScores, evaluateBestHand } from './handEval.js';
import type { Card } from '../protocol.js';

function c(rank: Card['rank'], suit: Card['suit']): Card {
  return { rank, suit };
}

describe('handEval', () => {
  it('detects royal flush', () => {
    const hand = evaluateBestHand([
      c('A', 's'),
      c('K', 's'),
      c('Q', 's'),
      c('J', 's'),
      c('T', 's'),
      c('2', 'h'),
      c('3', 'd'),
    ]);
    assert.equal(hand.category, 'royal_flush');
  });

  it('detects full house over flush board pieces', () => {
    const hand = evaluateBestHand([
      c('A', 'h'),
      c('A', 'd'),
      c('A', 'c'),
      c('K', 's'),
      c('K', 'h'),
      c('2', 's'),
      c('3', 's'),
    ]);
    assert.equal(hand.category, 'full_house');
  });

  it('detects wheel straight', () => {
    const hand = evaluateBestHand([
      c('A', 'h'),
      c('2', 'd'),
      c('3', 'c'),
      c('4', 's'),
      c('5', 'h'),
    ]);
    assert.equal(hand.category, 'straight');
    assert.equal(hand.score[1], 5);
  });

  it('compares two pair correctly', () => {
    const a = evaluateBestHand([
      c('A', 'h'),
      c('A', 'd'),
      c('K', 'c'),
      c('K', 's'),
      c('2', 'h'),
    ]);
    const b = evaluateBestHand([
      c('A', 'c'),
      c('A', 's'),
      c('Q', 'c'),
      c('Q', 's'),
      c('K', 'h'),
    ]);
    assert.ok(compareScores(a.score, b.score) > 0);
  });
});
