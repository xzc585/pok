import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import assert from 'node:assert/strict';

const source = readFileSync(new URL('../public/table_actions.js', import.meta.url), 'utf8');
const waiting = { roomCode: 'ABC123', handNumber: 1, phase: 'flop', yourSeat: 0, currentSeat: 1,
  seats: [0, 1].map(seat => ({seat, id: 'P'+seat, bet: 0, chips: 100, connected: true})), settings: {}, pot: 40 };
const legal = { check: true, callAmount: 0, fold: true, raise: true, allIn: true, minRaise: 10, maxRaise: 100 };
const turn = { ...waiting, currentSeat: 0, legalActions: legal };

function fixture() {
  const elements = {}, sent = [], events = {};
  function element(id) {
    return elements[id] ??= {
      classList: {toggle: (_, hidden) => {elements[id].hidden = hidden;}},
      setAttribute() {}, children: [], querySelectorAll: () => [], querySelector: () => null,
    };
  }
  const document = { getElementById: element, hidden: false, addEventListener(name, fn) {events[name] = fn;} };
  const controls = runInNewContext(source+'; createTurnControls', {document, window: document})(
    msg => {sent.push(JSON.parse(JSON.stringify(msg))); return true;}, () => {});
  const update = (room, id = 'P0') => controls.update(room, id);
  const press = (id, dataset) => element(id).onclick({target: {closest: () => ({dataset})}});
  const arm = () => {update(waiting); element('btnPrecheck').onclick();};
  const act = act => press('actBtns', {act});
  return {controls, element, sent, arm, update, act, press, events, document};
}

test('能过则过只执行一次，重复快照和补发倒计时不重复出手', () => {
  const t = fixture();
  t.arm();
  t.update(turn);
  t.update({...turn, actionDeadline: Date.now() + 25000});
  t.act('check');
  assert.deepEqual(t.sent, [{type: 'action', action: 'check'}]);
});

test('切后台、离桌、切换玩家、换手或换轮后不代打', () => {
  for (const cancel of [
    t => t.controls.reset(), t => t.events.pagehide(),
    t => t.update({...waiting, phase: 'turn'}),
    t => t.update({...waiting, handNumber: 2}),
    t => t.update(waiting, 'P1'), t => t.update({...waiting, isSpectator: true}),
    t => t.update({...waiting, sessionEnded: true}),
    t => t.update({...waiting, roomCode: 'DEF123'}),
    t => t.element('btnPrecheck').onclick(),
  ]) {
    const t = fixture();
    t.arm();
    cancel(t);
    t.update(turn);
    assert.equal(t.sent.length, 0);
  }
});

test('遇到加注取消，不代跟、不代弃，等待本人选择', () => {
  const t = fixture();
  t.arm();
  t.update({...turn, seats: [turn.seats[0], {...turn.seats[1], bet: 10}],
    legalActions: {...legal, check: false, call: true, callAmount: 10}});
  assert.equal(t.sent.length, 0);
  assert.equal(t.element('actBtns').hidden, false);
  t.act('call');
  t.act('call');
  assert.deepEqual(t.sent, [{type:'action',action:'call'}]);
});

test('快捷加注按跟齐后底池计算，协议金额包含本轮已投筹码', () => {
  const t = fixture();
  t.update({...turn, pot: 50, seats: [{...turn.seats[0],bet: 5},{...turn.seats[1],bet: 15}],
    legalActions: {...legal,check:false,call:true,callAmount:10,minRaise:25}});
  assert.match(t.element('raiseOptions').innerHTML, /半池 45/);
  assert.match(t.element('raiseOptions').innerHTML, /满池 75/);
  t.press('raiseBox', {raise:45});
  assert.match(t.element('raiseLabel').textContent, /再付 40 · 余 60/);
  t.act('raise');
  assert.deepEqual(t.sent, [{type:'action',action:'raise',amount:45}]);
});

test('免费弃牌、封顶、全下跟注都要确认，余额变化撤销旧确认', () => {
  const t = fixture();
  t.update(turn);
  t.act('fold');
  assert.match(t.element('actBtns').innerHTML, /确认弃牌/);
  t.act('cancel');
  t.press('raiseBox', {raise:100});
  t.act('raise');
  assert.match(t.element('actBtns').innerHTML, /确认全下/);
  t.update({...turn, seats: [{...turn.seats[0],chips:140},turn.seats[1]]});
  t.act('confirm');
  t.press('raiseBox', {raise:100});
  t.act('raise');
  assert.match(t.element('actBtns').innerHTML, /确认封顶/);
  t.act('cancel');
  t.update({...turn, legalActions: {fold:true,call:true,callAmount:100}});
  t.act('call');
  assert.match(t.element('actBtns').innerHTML, /确认跟注/);
  assert.equal(t.sent.length, 0);
  t.act('confirm');
  assert.deepEqual(t.sent, [{type:'action',action:'call'}]);
});
