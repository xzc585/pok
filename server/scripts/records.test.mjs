import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import assert from 'node:assert/strict';

// Execute the history section in isolation. The protocol may contain cards for
// other seats at showdown, so test what the client keeps after rendering.
const source = readFileSync(new URL('../public/app.js', import.meta.url), 'utf8');
const history = source.slice(source.indexOf('  function openRank()'), source.indexOf('  function queueProp('));
const board = ['T','J','Q','K','A'].map(rank => ({ rank, suit: 'h' }));
const me = { id: 'me', seat: 0, name: '小鱼', chips: 100, holeCards: [{rank:'4', suit:'c'},{rank:'A',suit:'d'}] };
const hidden = [{rank:'6',suit:'s'},{rank:'2',suit:'s'}];
const actions = [
  {phase:'preflop', name:'小鱼', seat:0, action:'small_blind', paid:5, to:5, pot:5, source:'system'},
  {phase:'preflop', name:'小龙', seat:1, action:'big_blind', paid:10, to:10, pot:15, source:'system', holeCards:hidden},
  {phase:'preflop', name:'小鱼', seat:0, action:'call', paid:5, to:10, pot:20, source:'player'},
  {phase:'preflop', name:'小龙', seat:1, action:'check', paid:0, to:10, pot:20, source:'timeout'},
  {phase:'flop', name:'小鱼', seat:0, action:'all_in', paid:70, to:70, pot:90, source:'player'},
  {phase:'flop', name:'小龙', seat:1, action:'all_in', paid:50, to:50, pot:140, source:'player'},
  {phase:'flop', name:'小鱼', seat:0, action:'refund', paid:20, to:50, pot:120, source:'system'},
];
const result = {
  roomCode: 'ABCDEF', handNumber: 4, communityCards: board, pot: 120, actions,
  winners: [{name:'小鱼', seat:0, potIndex:0, amount:60}, {name:'小龙', seat:1, potIndex:0, amount:60, holeCards:hidden}],
};

function fixture() {
  const room = {roomCode:result.roomCode, phase:'hand_over', handNumber:4, isWaiting:true, yourSeat:0,
    seats:[me,{id:'other',seat:1,name:'小龙',chips:20,holeCards:hidden}], communityCards:board };
  const state = {room, roomReady:true, playerId:'me'};
  const nodes = {};
  const $ = id => nodes[id] ??= {remove(){}, classList: {toggle(){ }}, innerHTML:''};
  const noop = () => {};
  const api = runInNewContext(history + '\n({records, showResult, updateRecords, clearRecords, replayFrames, personalTotals, handCards, moveLabel})',
    { $, state, document:{ hidden:true }, clearTimeout, hide:noop, show:noop, hideChatPop:noop, closeRebuyModal:noop, hidePropPop:noop,
      cardHtml: c => c.rank + c.suit, escapeHtml: String });
  api.updateRecords(room);
  return { ...api, room, $ };
}

test('只记录本人底牌，按轮展示公共牌，退款、超时、补发和同池平分可回顾', () => {
  const f = fixture();
  f.showResult(result);
  f.showResult(result);
  assert.equal(f.records.entries.length,1);
  const entry = f.records.entries[0];
  assert.equal(entry.received,60);
  assert.equal(JSON.stringify(entry.hole),JSON.stringify(me.holeCards));
  assert.ok(!JSON.stringify(entry).includes('"suit":"s"'));
  assert.ok(!JSON.stringify(entry).includes('holeCards'));
  assert.match(f.$('resultBody').innerHTML,/主池/);
  assert.match(f.moveLabel(entry.actions[3]),/超时过牌/);
  assert.match(f.moveLabel(entry.actions[6]),/退回 20/);
  const frames = f.replayFrames(entry);
  assert.equal(frames[6].pot,120);
  assert.deepEqual(Array.from(frames.slice(-3),x=>x.street),[2,3,4]);
  assert.doesNotMatch(f.handCards(entry,0),/Th/);
  assert.match(f.handCards(entry,3),/ThJhQh/);
  assert.doesNotMatch(f.handCards(entry,3),/Kh/);
});

test('旧协议仍提供结算，错桌、错手、错牌面被忽略，动作不完整则不展示复盘', () => {
  const f = fixture();
  for (const invalid of [{roomCode:'other'},{handNumber:1},{communityCards:board.slice(0,3)}]) {
    f.showResult({...result,...invalid});
  }
  assert.equal(f.records.entries.length,0);
  f.showResult({...result,handNumber:undefined,actions:undefined});
  assert.equal(f.records.entries.length,1);
  assert.equal(f.records.entries[0].received,60);
  assert.doesNotMatch(f.$('resultBody').innerHTML,/逐步复盘/);
  f.room.handNumber++;
  f.updateRecords(f.room);
  f.showResult({...result,handNumber:5,actions:[...actions,{...actions[0], action:'other'}]});
  assert.equal(f.records.entries[0].actions.length,0);
});

test('观战和未发到两张底牌的手不参与统计，手号跳过或换局中断连胜', () => {
  const f = fixture();
  f.room.isSpectator = true;
  f.showResult(result);
  assert.equal(f.records.entries[0].hole.length,0);
  const personal = (hand,session=2,received=100) => ({hand,session,received,hole:me.holeCards});
  const stats = f.personalTotals([personal(8),personal(7),personal(5),f.records.entries[0],
    personal(3),personal(2,2,0),personal(1),personal(8,1,110),{...personal(7,1),hole:[]}]);
  assert.deepEqual({...stats},{played:7, won:6, best:110, longest:2});
  const gap = f.personalTotals([personal(3),personal(2,1),personal(1,1)]);
  assert.equal(gap.longest,2);
});

test('多个底池按手合计，窗口最多 20 手，离桌清空', () => {
  const f = fixture();
  const winners = [...result.winners, { name:'小鱼', seat:0, potIndex:1, amount:35 }];
  for (let n = 4; n <= 26; n++) {
    f.room.handNumber = n;
    f.updateRecords(f.room);
    f.showResult({...result,winners,handNumber:n,pot:155});
  }
  assert.match(f.$('resultBody').innerHTML,/边池 1/);
  assert.equal(f.$('rankResult').textContent, '底池 155 · 小鱼 分得 95 · 小龙 分得 60');
  assert.equal(f.records.entries.length,20);
  assert.deepEqual({...f.personalTotals(f.records.entries)},{played:20,won:20,best:95,longest:20});
  f.clearRecords();
  assert.equal(f.records.entries.length,0);
  assert.equal(f.$('handList').textContent,'');
});
