import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { SeatPlayer } from '../game/PokerEngine.js';
import type { LegalActions, Card } from '../protocol.js';
import { decideBotAction } from './BotAI.js';

const legal: LegalActions = { check:true, call:false, callAmount:0, fold:true,
  allIn:true, raise:true, minRaise:20, maxRaise:200 };
const board: Card[] = [{rank:'3',suit:'h'},{rank:'8',suit:'c'},{rank:'J',suit:'d'}];
const weak: Card[] = [{rank:'2',suit:'s'},{rank:'7',suit:'d'}];
const strong: Card[] = [{rank:'J',suit:'s'},{rank:'J',suit:'c'}];
function play(name: string, cards: Card[], roll: number, moves=legal) {
  const bot = {name, holeCards: cards, chips:300, bet:0} as SeatPlayer;
  return decideBotAction(bot, board, moves, 100, 10, () => roll);
}

test('同一牌面下不同机器人有不同虚张声势频率与加注尺度', () => {
  assert.equal(play('大亨', weak, .2).action, 'raise');
  assert.equal(play('投资人', weak, .2).action, 'check');
  assert.equal(play('土豪', strong, .3).amount, 90);
  assert.equal(play('投资人', strong, .3).amount, 40);
  assert.equal(play('庄家', strong, .3).amount, 60);
  assert.equal(play('资本家', strong, .3).amount, 70);
});
test('任何性格均不越过上限、短筹和仅跟弃限制', () => {
  for (const name of ['资本家','土豪','庄家','投资人','大亨','神秘人','constructor']) {
    for (let i = 0; i < 100; i++) {
      const capped = play(name, strong, i/100, {...legal, minRaise:22, maxRaise:23});
      if (capped.action === 'raise') assert.ok(capped.amount! >= 22 && capped.amount! <= 23);
      else assert.equal(capped.action,'check');
      const short = play(name, weak, i/100, {...legal, raise:false, check:false, call:true,
        callAmount:300, allIn:false});
      assert.ok(['call','fold'].includes(short.action));
    }
  }
});
