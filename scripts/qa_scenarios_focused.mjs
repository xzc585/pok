/**
 * Focused scenario checks against deployed server (short).
 * mid-hand rebuy / sit during sessionEnd / host leave + spectators / session vote
 */
const WS_URL = process.argv[2] || 'ws://81.69.249.166:8080/ws';
const results = {};

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

class C {
  constructor(name) {
    this.name = name;
    this.ws = null;
    this.state = null;
    this.roomCode = null;
    this.playerId = null;
    this.errors = [];
    this.pending = new Map();
  }
  connect() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(WS_URL);
      this.ws = ws;
      const t = setTimeout(() => reject(new Error('connect timeout')), 12000);
      ws.addEventListener('open', () => {
        clearTimeout(t);
        resolve();
      });
      ws.addEventListener('message', (ev) => {
        const msg = JSON.parse(String(ev.data));
        const arr = this.pending.get(msg.type);
        if (arr?.length) arr.shift().resolve(msg);
        if (msg.type === 'error') this.errors.push(msg.message);
        if (msg.type === 'room_created' || msg.type === 'joined' || msg.type === 'reconnected') {
          this.roomCode = msg.roomCode;
          this.playerId = msg.playerId;
        }
        if (msg.type === 'room_state') this.state = msg.state;
      });
      ws.addEventListener('error', () => {});
    });
  }
  send(m) {
    this.ws.send(JSON.stringify(m));
  }
  waitType(type, ms = 12000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`timeout ${type}`)), ms);
      const entry = {
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v);
        },
      };
      if (!this.pending.has(type)) this.pending.set(type, []);
      this.pending.get(type).push(entry);
    });
  }
  async waitState(pred, ms = 20000, label = 'state') {
    const deadline = Date.now() + ms;
    while (Date.now() < deadline) {
      if (this.state && pred(this.state)) return this.state;
      await sleep(50);
    }
    throw new Error(`timeout ${label}`);
  }
  close() {
    try {
      this.ws?.close();
    } catch {
      /* ignore */
    }
  }
}

async function actLoop(clients, stopAt) {
  while (Date.now() < stopAt) {
    for (const c of clients) {
      const st = c.state;
      if (!st || st.isSpectator || st.sessionEnded) continue;
      if (st.awaitingReady && !st.youReady && st.phase === 'hand_over') {
        const me = st.seats?.find((s) => s.seat === st.yourSeat);
        if (me?.chips > 0) c.send({ type: 'ready' });
      }
      if (
        st.legalActions &&
        st.currentSeat != null &&
        st.yourSeat === st.currentSeat
      ) {
        const la = st.legalActions;
        if (la.check) c.send({ type: 'action', action: 'check' });
        else if (la.call) c.send({ type: 'action', action: 'call' });
        else if (la.fold) c.send({ type: 'action', action: 'fold' });
      }
      if (st.sessionEnded && !st.isSpectator) {
        c.send({ type: 'session_choice', choice: 'continue' });
      }
    }
    await sleep(400);
  }
}

async function main() {
  const suffix = Date.now().toString(36).slice(-3);
  const A = new C(`焦甲${suffix}`);
  const B = new C(`焦乙${suffix}`);
  const C2 = new C(`焦丙${suffix}`);
  const D = new C(`焦丁${suffix}`);
  const humans = [A, B, C2, D];
  for (const c of humans) await c.connect();

  // Create room
  const createdP = A.waitType('room_created');
  A.send({ type: 'create_room', name: A.name, avatarId: 1, startingChips: 200, bigBlind: 20, maxRaise: 200 });
  await createdP;
  await A.waitState((s) => !!s.roomCode, 10000, 'host state');
  const code = A.roomCode;
  console.log('room', code);

  for (const c of [B, C2, D]) {
    const jp = c.waitType('joined');
    c.send({ type: 'join_room', roomCode: code, name: c.name, avatarId: 2 });
    await jp;
    await c.waitState((s) => s.yourSeat != null, 10000, 'seat');
  }
  A.send({ type: 'add_bot' });
  A.send({ type: 'add_bot' });
  await sleep(400);
  A.send({ type: 'start_game' });

  // Play until mid-hand
  await A.waitState(
    (s) => s.phase === 'preflop' || s.phase === 'flop' || s.phase === 'turn',
    30000,
    'mid hand',
  );
  const me = A.state.seats.find((s) => s.seat === A.state.yourSeat);
  const chips0 = me.chips;
  const folded0 = me.folded;
  const allIn0 = me.allIn;
  A.errors = [];
  A.send({ type: 'broke_bonus' });
  await sleep(1200);
  const me2 = A.state.seats.find((s) => s.seat === A.state.yourSeat);
  results.midHandRebuy = {
    chipsDelta: me2.chips - chips0,
    foldedSame: me2.folded === folded0,
    allInSame: me2.allIn === allIn0,
    errors: [...A.errors],
    ok: me2.chips >= chips0 + 100 && me2.folded === folded0 && me2.allIn === allIn0,
  };
  console.log('midHandRebuy', results.midHandRebuy);

  // Voluntary leave mid-hand (B)
  await B.waitState(
    (s) => s.phase !== 'waiting' && s.phase !== 'hand_over' && !s.sessionEnded,
    60000,
    'hand for leave',
  );
  // Keep acting others while B leaves
  const playP = actLoop([A, C2, D], Date.now() + 8000);
  B.send({ type: 'leave_room' });
  await sleep(1000);
  const still = A.state?.seats?.find((s) => s.name === B.name);
  results.voluntaryLeave = {
    stillSeated: !!still,
    chips: still?.chips,
    phase: A.state?.phase,
    ok: !still || still.chips === 0 || still.folded === true,
  };
  console.log('voluntaryLeave', results.voluntaryLeave);
  await playP;

  // B rejoins as spectator (after mid-hand leave ghost: should get joined + isSpectator)
  B.errors = [];
  B.state = null;
  const jp = Promise.race([
    B.waitType('joined', 15000),
    B.waitType('reconnected', 15000),
  ]);
  B.send({ type: 'join_room', roomCode: code, name: B.name, avatarId: 2, spectate: true });
  try {
    const msg = await jp;
    await B.waitState((s) => !!s, 10000, 'spectate state');
    results.rejoinSpectate = {
      ok: !!B.state?.isSpectator,
      msgType: msg.type,
      isSpectator: !!B.state?.isSpectator,
      yourSeat: B.state?.yourSeat ?? null,
    };
  } catch (e) {
    results.rejoinSpectate = { ok: false, error: String(e), errors: [...B.errors] };
  }
  console.log('rejoinSpectate', results.rejoinSpectate);

  // Drive to session end: play aggressively until someone broke
  const deadline = Date.now() + 180000;
  while (Date.now() < deadline && !A.state?.sessionEnded) {
    for (const c of [A, C2, D]) {
      const st = c.state;
      if (!st || st.isSpectator) continue;
      if (st.sessionEnded) {
        // mismatch once then align
        if (c === C2 && !results._mismatch) {
          c.send({ type: 'session_choice', choice: 'new_game' });
          results._mismatch = true;
        } else c.send({ type: 'session_choice', choice: 'continue' });
        continue;
      }
      if (st.awaitingReady && !st.youReady && st.phase === 'hand_over') {
        const me = st.seats?.find((s) => s.seat === st.yourSeat);
        if (me && me.chips <= 0) c.send({ type: 'broke_bonus' });
        else if (me?.chips > 0) c.send({ type: 'ready' });
      }
      if (st.legalActions && st.currentSeat === st.yourSeat) {
        const la = st.legalActions;
        // prefer all-in / call to accelerate bust
        if (la.allIn && Math.random() < 0.45) c.send({ type: 'action', action: 'all_in' });
        else if (la.raise && Math.random() < 0.4) {
          c.send({ type: 'action', action: 'raise', amount: la.maxRaise });
        } else if (la.call) c.send({ type: 'action', action: 'call' });
        else if (la.check) c.send({ type: 'action', action: 'check' });
        else if (la.fold) c.send({ type: 'action', action: 'fold' });
      }
    }
    // spectator tries sit when session ended
    if (A.state?.sessionEnded && B.state?.isSpectator && !results.sitDuringSessionEnd) {
      B.errors = [];
      B.send({ type: 'sit_down' });
      await sleep(700);
      const rejected = B.errors.some(
        (m) => m.includes('表决') || m.includes('会话') || m.includes('入座'),
      );
      results.sitDuringSessionEnd = {
        ok: rejected || B.state?.isSpectator,
        errors: [...B.errors],
        stillSpectator: !!B.state?.isSpectator,
      };
      console.log('sitDuringSessionEnd', results.sitDuringSessionEnd);
      // resolve votes
      for (const c of [A, C2, D]) c.send({ type: 'session_choice', choice: 'continue' });
      await sleep(1000);
      results.sessionVote = {
        ended: !!A.state?.sessionEnded,
        mismatchSeen: !!results._mismatch,
        afterContinueEnded: !!A.state?.sessionEnded,
      };
    }
    await sleep(350);
  }
  if (!results.sitDuringSessionEnd) {
    results.sitDuringSessionEnd = { ok: false, skip: 'no session end in 3min' };
  }

  // Host leave with spectators: ensure B spectating, A is host leave
  // If room dead, recreate quickly
  let roomCode = A.roomCode || code;
  if (!A.state || A.roomGone) {
    console.log('room lost before host-leave test, recreating');
    for (const c of humans) {
      c.state = null;
      c.roomCode = null;
    }
    const cp = A.waitType('room_created');
    A.send({ type: 'create_room', name: A.name, avatarId: 1 });
    await cp;
    roomCode = A.roomCode;
    for (const c of [C2, D]) {
      const j = c.waitType('joined');
      c.send({ type: 'join_room', roomCode, name: c.name, avatarId: 2 });
      await j;
    }
    const j = B.waitType('joined');
    B.send({ type: 'join_room', roomCode, name: B.name, avatarId: 2, spectate: true });
    await j;
    await B.waitState((s) => s.isSpectator, 8000, 'spec2');
    A.send({ type: 'add_bot' });
    await sleep(300);
  } else if (!B.state?.isSpectator) {
    B.send({ type: 'leave_room' });
    await sleep(500);
    const j = B.waitType('joined');
    B.send({ type: 'join_room', roomCode, name: B.name, avatarId: 2, spectate: true });
    await j;
    await B.waitState((s) => s.isSpectator, 8000, 'spec3');
  }

  const seatCountBefore = B.state?.seats?.length;
  A.send({ type: 'leave_room' });
  await sleep(1200);
  results.hostLeaveWithSpectators = {
    spectatorStillInRoom: !!B.state && B.state.roomCode === roomCode,
    spectatorCount: B.state?.spectatorCount,
    seats: B.state?.seats?.length,
    seatCountBefore,
    ok: !!B.state && (B.state.roomCode === roomCode || B.state.isSpectator),
  };
  console.log('hostLeaveWithSpectators', results.hostLeaveWithSpectators);

  for (const c of humans) c.close();
  console.log('RESULTS', JSON.stringify(results, null, 2));
}

main().catch((e) => {
  console.error(e);
  console.log('RESULTS', JSON.stringify(results, null, 2));
  process.exit(1);
});
