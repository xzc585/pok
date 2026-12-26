import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { test, type TestContext } from 'node:test';
import { WebSocket } from 'ws';
import type { ClientMessage, CreateRoomOptions, RoomListItem, RoomStatePayload, ServerMessage } from '../protocol.js';
import { RoomManager } from './RoomManager.js';

// 通过真实消息入口测试房间，模拟 WebSocket 和时钟，不依赖网络或实际等待。
class Peer extends EventEmitter {
  readyState: number = WebSocket.OPEN;
  states: RoomStatePayload[] = [];
  rooms: RoomListItem[] = [];
  results = 0;
  result?: Extract<ServerMessage, {type:'hand_result'}>['result'];
  private expectedError?: RegExp;

  constructor(manager: RoomManager) {
    super();
    manager.attach(this as unknown as WebSocket);
  }

  send(raw: string) {
    const msg: ServerMessage = JSON.parse(raw);
    if (msg.type === 'room_state') this.states.push(msg.state);
    if (msg.type === 'room_list') this.rooms = msg.rooms;
    if (msg.type === 'hand_result') {
      this.results++;
      this.result = msg.result;
    }
    if (msg.type === 'error') {
      if (!this.expectedError) assert.fail(msg.message);
      assert.match(msg.message, this.expectedError);
      this.expectedError = undefined;
    }
  }

  request(msg: ClientMessage, expectedError?: RegExp) {
    this.expectedError = expectedError;
    this.emit('message', JSON.stringify(msg));
    assert.equal(this.expectedError, undefined, '缺少预期的错误消息');
  }

  close() {
    this.readyState = WebSocket.CLOSED;
    this.emit('close');
  }

  get state() {
    return this.states[this.states.length - 1];
  }
}

function setup(t: TestContext, options: CreateRoomOptions = {}) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const a = new Peer(manager);
  const b = new Peer(manager);
  a.request({ type: 'create_room', name: 'A', ...options });
  const { roomCode } = a.state;
  b.request({ type: 'join_room', name: 'B', roomCode });
  a.states.length = b.states.length = 0;
  a.request({ type: 'start_game' });
  assert.equal(a.states.length, 1);
  assert.equal(b.states.length, 1);
  assert.equal(a.state.currentSeat, 0);
  assert.equal(a.state.actionDeadline, Date.now() + 30_000);
  function reconnect(name: string) {
    const peer = new Peer(manager);
    peer.request({ type: 'reconnect', name, roomCode });
    assert.equal(peer.states.length, 1);
    return peer;
  }
  return { a, b, reconnect, tick: (ms: number) => t.mock.timers.tick(ms) };
}

test('大厅与牌桌同步翻前房规，旧客户端和非布尔参数保持仅大盲可加注', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const viewer = new Peer(manager);
  for (const value of [undefined, true, false, 'true', 1, null]) {
    const a = new Peer(manager);
    const b = new Peer(manager);
    a.request({ type: 'create_room', name: 'A', allowPreflopRaise: value as boolean | undefined });
    const { roomCode } = a.state;
    viewer.request({ type: 'list_rooms' });
    const item = viewer.rooms.find((r) => r.roomCode === roomCode);
    assert.equal(item?.allowPreflopRaise, value === true);
    b.request({ type: 'join_room', name: 'B', roomCode });
    assert.equal(b.state.settings.allowPreflopRaise, value === true);
    a.request({ type: 'start_game' });
    assert.equal(a.state.legalActions?.raise, value === true);
    assert.equal(a.state.legalActions?.allIn, value === true);
  }
});

test('开放翻前房规在重连和下一手保留，非法加注不影响底池或计时', (t) => {
  const { a, b, reconnect } = setup(t, { allowPreflopRaise: true });
  const { pot, actionDeadline } = a.state;
  a.request({ type: 'action', action: 'raise', amount: 35.5 }, /整数/);
  a.request({ type: 'action', action: 'raise', amount: 'x' as unknown as number }, /整数/);
  a.close();
  const back = reconnect('A');
  assert.equal(back.state.settings.allowPreflopRaise, true);
  assert.equal(back.state.actionDeadline, actionDeadline);
  assert.equal(back.state.pot, pot);
  back.request({ type: 'action', action: 'raise', amount: 35 });
  assert.equal(b.state.legalActions?.callAmount, 25);
  b.request({ type: 'action', action: 'fold' });
  back.request({ type: 'ready' });
  b.request({ type: 'ready' });
  assert.equal(b.state.handNumber, 2);
  assert.equal(b.state.currentSeat, 1);
  assert.equal(b.state.legalActions?.raise, true);
});

test('两人下盲注后都已全下，立即发完结算，进入表决且无残留行动倒计时', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  t.mock.method(Math, 'random', () => 0.99);
  const manager = new RoomManager();
  const a = new Peer(manager);
  const b = new Peer(manager);
  a.request({ type: 'create_room', name: 'A', startingChips: 100, bigBlind: 200 });
  b.request({ type: 'join_room', name: 'B', roomCode: a.state.roomCode });
  a.request({ type: 'start_game' });
  for (const peer of [a, b]) {
    const s = peer.state;
    assert.equal(s.phase, 'hand_over');
    assert.equal(s.communityCards.length, 5);
    assert.equal(s.seats[0].chips + s.seats[1].chips, 200);
    assert.equal(s.currentSeat, null);
    assert.equal(s.legalActions, null);
    assert.equal(s.actionDeadline, null);
    assert.equal(s.sessionEnded, true);
    assert.equal(s.sessionVotes.length, 2);
    assert.equal(peer.results, 1);
  }
  t.mock.timers.tick(30_001);
  assert.equal(a.results, 1);
  assert.equal(a.state.actionDeadline, null);
});

test('默认房每次补 500，观战、连点及超过 10 次不入账', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const a = new Peer(manager);
  const observer = new Peer(manager);
  a.request({ type: 'create_room', name: 'A' });
  observer.request({ type: 'spectate_room', name: 'B', roomCode: a.state.roomCode });
  observer.request({ type: 'broke_bonus' }, /未入座/);
  a.request({ type: 'broke_bonus' });
  assert.equal(a.state.seats[0].chips, 1500);
  a.request({ type: 'broke_bonus' }, /太快/);
  for (let i = 2; i <= 10; i++) {
    t.mock.timers.tick(800);
    a.request({ type: 'broke_bonus' });
    assert.equal(a.state.seats[0].chips, 1000 + i * 500);
    assert.equal(a.state.yourRebuyCount, i);
  }
  t.mock.timers.tick(800);
  a.request({ type: 'broke_bonus' }, /已达上限/);
  assert.equal(observer.state.ranking[0].totalBuyIn, 6000);
  assert.equal(observer.state.ranking[0].net, 0);
  assert.equal(observer.state.ranking[0].rebuyCount, 10);
});

test('自定义奇数起始筹码向下取半，局中补筹不改变弃牌、全下或底池', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const a = new Peer(manager);
  const b = new Peer(manager);
  const c = new Peer(manager);
  a.request({ type: 'create_room', name: 'A', startingChips: 999, bigBlind: 999 });
  const { roomCode } = a.state;
  b.request({ type: 'join_room', name: 'B', roomCode });
  c.request({ type: 'join_room', name: 'C', roomCode });
  a.request({ type: 'start_game' });
  a.request({ type: 'action', action: 'fold' });
  const { pot, actionDeadline } = b.state;
  a.request({ type: 'broke_bonus' });
  c.request({ type: 'broke_bonus' });
  assert.equal(b.state.seats[0].chips, 1498);
  assert.ok(b.state.seats[0].folded);
  assert.equal(b.state.seats[2].chips, 499);
  assert.ok(b.state.seats[2].allIn);
  assert.equal(b.state.pot, pot);
  assert.equal(b.state.currentSeat, 1);
  assert.equal(b.state.actionDeadline, actionDeadline);
});

test('破产后补筹仅加半份，开新一局才恢复完整初始筹码并重置次数', (t) => {
  t.mock.method(Math, 'random', () => 0.99);
  const { a, b } = setup(t, { startingChips: 100, bigBlind: 100 });
  a.request({ type: 'action', action: 'call' });
  assert.equal(b.state.seats[1].chips, 0);
  b.request({ type: 'broke_bonus' });
  assert.equal(b.state.seats[1].chips, 50);
  assert.equal(b.state.yourRebuyCount, 1);
  assert.equal(b.state.sessionEnded, true);
  a.request({ type: 'session_choice', choice: 'new_game' });
  b.request({ type: 'session_choice', choice: 'new_game' });
  assert.equal(b.state.phase, 'waiting');
  assert.equal(b.state.seats[1].chips, 100);
  assert.equal(b.state.yourRebuyCount, 0);
  const row = b.state.ranking.find((r) => r.name === 'B')!;
  assert.equal(row.totalBuyIn, 250);
  assert.equal(row.net, -100);
});

test('等待开局时房主断线满 5 分钟，留桌玩家立即收到房主移交和空座', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const a = new Peer(manager);
  const b = new Peer(manager);
  a.request({ type: 'create_room', name: 'A' });
  b.request({ type: 'join_room', name: 'B', roomCode: a.state.roomCode });
  const previousHost = a.state.hostId;
  a.close();
  t.mock.timers.tick(299_999);
  assert.equal(b.state.hostId, previousHost);
  assert.equal(b.state.seats.length, 2);
  const count = b.states.length;
  t.mock.timers.tick(1);
  assert.equal(b.states.length, count + 1);
  assert.equal(b.state.seats.length, 1);
  assert.equal(b.state.seats[0].name, 'B');
  assert.equal(b.state.hostId, b.state.seats[0].id);
});

test('当前行动位断线保留时限，回座后可在原截止前继续行动', (t) => {
  const { a, b, reconnect, tick } = setup(t);
  const deadline = a.state.actionDeadline;
  tick(5_000);
  a.close();
  assert.equal(b.state.seats[0].connected, false);
  assert.equal(b.state.seats[0].folded, false);
  assert.equal(b.state.actionDeadline, deadline);
  tick(24_999);
  const back = reconnect('A');
  assert.equal(back.state.actionDeadline, deadline);
  assert.ok(back.state.legalActions?.call);
  assert.deepEqual(back.state.seats[0].holeCards, a.state.seats[0].holeCards);
  assert.equal(b.state.seats[0].holeCards, undefined);
  back.request({ type: 'action', action: 'call' });
  tick(1);
  assert.equal(back.states.length, 2);
  assert.equal(b.states.length, 4);
  assert.equal(b.state.currentSeat, 1);
  assert.equal(b.state.actionDeadline, Date.now() + 29_999);
  assert.ok(b.state.legalActions?.check);
});

test('面对下注断线，原倒计时归零才弃牌并只结算一次', (t) => {
  const { a, b, tick } = setup(t);
  tick(27_000);
  a.close();
  tick(2_999);
  assert.equal(b.state.phase, 'preflop');
  assert.equal(b.state.currentSeat, 0);
  tick(1);
  assert.equal(b.state.phase, 'hand_over');
  assert.equal(b.state.seats[0].folded, true);
  assert.equal(b.state.actionDeadline, null);
  assert.ok(b.state.awaitingReady);
  assert.equal(b.results, 1);
});

test('可以过牌时断线不立刻过牌，到期后离线玩家下轮只有 8 秒', (t) => {
  const { a, b, tick } = setup(t);
  a.request({ type: 'action', action: 'call' });
  assert.ok(b.state.legalActions?.check);
  tick(2_000);
  b.close();
  tick(27_999);
  assert.equal(a.state.phase, 'preflop');
  tick(1);
  assert.equal(a.state.phase, 'flop');
  assert.equal(a.state.currentSeat, 1);
  assert.equal(a.state.actionTimeoutSec, 8);
  assert.equal(a.state.actionDeadline, Date.now() + 8_000);
  tick(8_000);
  assert.equal(a.state.seats[1].lastAction, 'check');
  assert.equal(a.state.currentSeat, 0);
  assert.equal(a.state.actionTimeoutSec, 30);
});

test('行动轮开始时已离线，回座不延长 8 秒，下一轮恢复 30 秒', (t) => {
  const { a, b, reconnect, tick } = setup(t);
  b.close();
  a.request({ type: 'action', action: 'call' });
  const deadline = Date.now() + 8_000;
  assert.equal(a.state.actionDeadline, deadline);
  tick(5_000);
  const back = reconnect('B');
  assert.equal(back.state.actionDeadline, deadline);
  assert.equal(back.state.actionTimeoutSec, 8);
  tick(3_000);
  assert.equal(back.state.phase, 'flop');
  assert.equal(back.state.currentSeat, 1);
  assert.equal(back.state.actionDeadline, Date.now() + 30_000);
  assert.equal(back.states.length, 2);
});

test('非行动位主动离桌仅弃自己的牌，原行动位保留操作权和截止时间', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100_000 });
  const manager = new RoomManager();
  const [a, b, c] = [new Peer(manager), new Peer(manager), new Peer(manager)];
  a.request({ type: 'create_room', name: 'A' });
  const { roomCode } = a.state;
  b.request({ type: 'join_room', name: 'B', roomCode });
  c.request({ type: 'join_room', name: 'C', roomCode });
  a.request({ type: 'start_game' });
  const { actionDeadline, currentSeat, pot } = a.state;
  assert.equal(currentSeat, 0);
  t.mock.timers.tick(5_000);
  b.request({ type: 'leave_room' });
  assert.equal(a.state.currentSeat, currentSeat);
  assert.equal(a.state.legalActions?.callAmount, 10);
  assert.equal(c.state.legalActions, null);
  assert.equal(a.state.actionDeadline, actionDeadline);
  assert.equal(a.state.pot, pot);
  t.mock.timers.tick(24_999);
  assert.equal(a.results, 0);
  t.mock.timers.tick(1);
  assert.equal(a.results, 1);
  assert.deepEqual(a.result?.actions?.filter(x => x.action === 'fold').map(x => [x.name, x.source]),
    [['B', 'leave'], ['A', 'timeout']]);
  assert.equal(a.state.actionDeadline, null);
});

test('主动离席仍立即弃牌并清理座位及计时器', (t) => {
  const { a, b, tick } = setup(t);
  a.request({ type: 'leave_room' });
  assert.equal(b.state.phase, 'hand_over');
  assert.equal(b.state.seats.length, 1);
  assert.equal(b.state.actionDeadline, null);
  const count = b.states.length;
  tick(30_000);
  assert.equal(b.states.length, count);
  assert.equal(b.results, 1);
});

test('表决期间未投票就断线，默认继续，仍能正常完成表决', (t) => {
  // 固定洗牌顺序，双方盲注和跟注后全下，保证不是平局。
  t.mock.method(Math, 'random', () => 0.99);
  const { a, b } = setup(t, { startingChips: 100, bigBlind: 100 });
  a.request({ type: 'action', action: 'call' });
  assert.equal(a.state.sessionEnded, true);
  const count = a.states.length;
  b.close();
  assert.equal(a.states.length, count + 1);
  assert.equal(a.state.sessionVotes.find((v) => v.seat === 1)?.choice, 'continue');
  a.request({ type: 'session_choice', choice: 'continue' });
  assert.equal(a.state.sessionEnded, false);
  assert.equal(a.state.awaitingReady, true);
});

test('弃牌结束后仅赢家本人保留自己的暗牌，复盘注明超时且不含底牌', (t) => {
  const { a, b, tick } = setup(t);
  tick(30_001);
  assert.equal(a.state.phase, 'hand_over');
  assert.equal(a.state.seats[1].holeCards, undefined);
  assert.equal(b.state.seats[1].holeCards?.length, 2);
  assert.deepEqual(a.result?.winners[0].holeCards, []);
  assert.equal(a.result?.actions?.find(step => step.action === 'fold')?.source, 'timeout');
  assert.ok(!JSON.stringify(b.result?.actions).includes('holeCards'));
  assert.equal(a.result?.handNumber, 1);
});

for (const roundHands of [10, 20]) {
  test(`${roundHands} 手一轮，达标后表决，继续保留筹码并回到初始盲注`, (t) => {
    const { a, b } = setup(t, { roundHands, bigBlind: 11, maxRaise: 35 });
    for (let i = 1; i <= roundHands; i++) {
      const expected = roundHands === 20 ? Math.min(35, 11 * Math.ceil(i / 5)) : 11;
      assert.equal(a.state.settings.roundHand, i);
      assert.equal(a.state.settings.bigBlind, expected);
      assert.equal(a.state.smallBlind, Math.floor(expected/2));
      assert.equal(Math.max(...a.state.seats.map(s => s.bet)), expected);
      const actor = a.state.currentSeat === 0 ? a : b;
      actor.request({ type: 'action', action: 'fold' });
      assert.equal(a.state.sessionEnded, i === roundHands);
      if (i === roundHands) {
        assert.equal(a.state.sessionEndedBy, null);
        assert.equal(a.state.settings.nextBigBlind, 11);
        assert.equal(a.state.awaitingReady, false);
        a.request({ type: 'ready' }, /排行榜/);
        a.request({ type: 'session_choice', choice: 'continue' });
        b.request({ type: 'session_choice', choice: 'continue' });
        assert.equal(a.state.awaitingReady, true);
      }
      a.request({type:'ready'});
      b.request({type:'ready'});
    }
    assert.equal(a.state.handNumber, roundHands + 1);
    assert.equal(a.state.settings.roundHand, 1);
    assert.equal(a.state.settings.bigBlind, 11);
    assert.equal(a.state.ranking.reduce((n,p) => n+p.totalBuyIn,0), 2000);
  });
}

test('非预设手数仍按自由局处理', t => {
  const {a} = setup(t, {roundHands: 1});
  a.request({type:'action',action:'fold'});
  assert.equal(a.state.settings.roundHands, 0);
  assert.equal(a.state.sessionEnded, false);
});

test('机器人回合无真人倒计时，切回真人时只广播一次带时限的状态', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'] });
  t.mock.method(Math, 'random', () => 0.99); // 大盲和翻牌圈均过牌
  const a = new Peer(new RoomManager());
  a.request({ type: 'create_room', name: 'A' });
  a.request({ type: 'add_bot' });
  a.request({ type: 'start_game' });
  a.states.length = 0;
  a.request({ type: 'action', action: 'call' });
  assert.equal(a.state.actionDeadline, null);
  t.mock.timers.tick(2_000);
  assert.equal(a.state.phase, 'flop');
  assert.equal(a.state.actionDeadline, null);
  t.mock.timers.tick(2_000);
  assert.equal(a.state.currentSeat, 0);
  assert.equal(a.state.actionDeadline, Date.now() + 30_000);
  assert.equal(a.states.length, 3);
});
