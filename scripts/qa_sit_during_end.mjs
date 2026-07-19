/** Force session end quickly; spectator sit_down must fail. */
const WS = process.argv[2] || 'ws://81.69.249.166:8080/ws';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

class C {
  constructor(n) {
    this.name = n;
    this.state = null;
    this.errors = [];
    this.pending = new Map();
  }
  connect() {
    return new Promise((res, rej) => {
      const ws = new WebSocket(WS);
      this.ws = ws;
      const t = setTimeout(() => rej(new Error('connect')), 10000);
      ws.addEventListener('open', () => {
        clearTimeout(t);
        res();
      });
      ws.addEventListener('message', (ev) => {
        const m = JSON.parse(String(ev.data));
        const a = this.pending.get(m.type);
        if (a?.length) a.shift().resolve(m);
        if (m.type === 'error') this.errors.push(m.message);
        if (m.type === 'room_created' || m.type === 'joined') this.roomCode = m.roomCode;
        if (m.type === 'room_state') this.state = m.state;
      });
    });
  }
  send(m) {
    this.ws.send(JSON.stringify(m));
  }
  waitType(type, ms = 12000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(type)), ms);
      if (!this.pending.has(type)) this.pending.set(type, []);
      this.pending.get(type).push({
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v);
        },
      });
    });
  }
  async wait(pred, ms = 60000) {
    const d = Date.now() + ms;
    while (Date.now() < d) {
      if (this.state && pred(this.state)) return this.state;
      await sleep(40);
    }
    throw new Error('wait');
  }
  close() {
    this.ws?.close();
  }
}

async function main() {
  const s = Date.now().toString(36).slice(-3);
  const A = new C(`末甲${s}`);
  const B = new C(`末乙${s}`);
  const Spec = new C(`末观${s}`);
  for (const c of [A, B, Spec]) await c.connect();
  const cp = A.waitType('room_created');
  A.send({
    type: 'create_room',
    name: A.name,
    avatarId: 1,
    startingChips: 80,
    bigBlind: 40,
    maxRaise: 200,
  });
  await cp;
  await A.wait((x) => !!x.roomCode);
  const code = A.roomCode;
  const jp = B.waitType('joined');
  B.send({ type: 'join_room', roomCode: code, name: B.name, avatarId: 2 });
  await jp;
  const sp = Spec.waitType('joined');
  Spec.send({
    type: 'join_room',
    roomCode: code,
    name: Spec.name,
    avatarId: 3,
    spectate: true,
  });
  await sp;
  await Spec.wait((x) => x.isSpectator);
  A.send({ type: 'start_game' });

  const deadline = Date.now() + 120000;
  while (Date.now() < deadline && !A.state?.sessionEnded) {
    for (const c of [A, B]) {
      const st = c.state;
      if (!st || st.sessionEnded) continue;
      if (st.awaitingReady && !st.youReady && st.phase === 'hand_over') {
        const me = st.seats.find((x) => x.seat === st.yourSeat);
        if (me && me.chips <= 0) c.send({ type: 'broke_bonus' });
        else if (me?.chips > 0) c.send({ type: 'ready' });
      }
      if (st.legalActions && st.currentSeat === st.yourSeat) {
        const la = st.legalActions;
        if (la.allIn) c.send({ type: 'action', action: 'all_in' });
        else if (la.call) c.send({ type: 'action', action: 'call' });
        else if (la.check) c.send({ type: 'action', action: 'check' });
        else if (la.fold) c.send({ type: 'action', action: 'fold' });
      }
    }
    await sleep(250);
  }

  const result = { sessionEnded: !!A.state?.sessionEnded, by: A.state?.sessionEndedBy };
  if (!A.state?.sessionEnded) {
    console.log(JSON.stringify({ ok: false, ...result, skip: 'no end' }));
    process.exit(2);
  }
  Spec.errors = [];
  Spec.send({ type: 'sit_down' });
  await sleep(800);
  const rejected = Spec.errors.some(
    (m) => m.includes('表决') || m.includes('会话') || m.includes('入座'),
  );
  result.sitDuringSessionEnd = {
    ok: rejected && Spec.state?.isSpectator,
    errors: Spec.errors,
    stillSpectator: !!Spec.state?.isSpectator,
  };
  // vote continue
  A.send({ type: 'session_choice', choice: 'continue' });
  B.send({ type: 'session_choice', choice: 'new_game' });
  await sleep(600);
  result.mismatch = !!A.state?.sessionVoteMismatch;
  A.send({ type: 'session_choice', choice: 'continue' });
  B.send({ type: 'session_choice', choice: 'continue' });
  await sleep(1000);
  result.afterAlignEnded = !!A.state?.sessionEnded;
  console.log(JSON.stringify(result, null, 2));
  for (const c of [A, B, Spec]) c.close();
  process.exit(result.sitDuringSessionEnd?.ok ? 0 : 1);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
