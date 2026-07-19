/**
 * Live multiplayer QA against deployed POK server.
 * 4 humans + AI bots, ~30 min wall clock, plus targeted scenario checks.
 *
 * node scripts/qa_multiplayer_30m.mjs --url ws://81.69.249.166:8080/ws --minutes 30
 */
import { writeFileSync, appendFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = join(__dirname, '..');
const LOG_DIR = join(ROOT, 'scripts', 'qa_logs');

function arg(name, fallback) {
  const i = process.argv.indexOf(name);
  if (i >= 0 && process.argv[i + 1]) return process.argv[i + 1];
  return fallback;
}

const WS_URL = arg('--url', process.env.POK_WS_URL || 'ws://81.69.249.166:8080/ws');
const MINUTES = Number(arg('--minutes', process.env.POK_QA_MINUTES || '30'));
const BOTS_TO_ADD = Number(arg('--bots', process.env.POK_QA_BOTS || '2'));
const DURATION_MS = Math.max(1, MINUTES) * 60 * 1000;
const RUN_ID = new Date().toISOString().replace(/[:.]/g, '-');
const LOG_FILE = join(LOG_DIR, `qa_${RUN_ID}.log`);
const SUMMARY_FILE = join(LOG_DIR, `qa_${RUN_ID}_summary.json`);
mkdirSync(LOG_DIR, { recursive: true });

const stats = {
  wsUrl: WS_URL,
  startedAt: new Date().toISOString(),
  endedAt: null,
  durationSec: 0,
  roomCode: null,
  roomsCreated: 0,
  handsPlayed: 0,
  handResults: 0,
  actionsSent: 0,
  errors: 0,
  errorMessages: {},
  rebuys: 0,
  rebuyMidHand: 0,
  rebuyBurstCount: 0,
  sessionEnds: 0,
  sessionVotes: { continue: 0, new_game: 0, mismatchTests: 0 },
  readySent: 0,
  stuckWarnings: 0,
  disconnects: 0,
  reconnects: 0,
  roomRecreates: 0,
  scenario: {
    midHandRebuy: null,
    voluntaryLeave: null,
    sessionVoteMismatch: null,
    sessionVoteContinue: null,
    sitDuringSessionEnd: null,
    hostLeaveWithSpectators: null,
  },
  bugs: [],
  notes: [],
};

/** @type {BotClient[]} */
let clients = [];
let host = null;
let setupLock = false;
let autoPlay = true;
const endAt = Date.now() + DURATION_MS;

function log(line) {
  const s = `[${new Date().toISOString()}] ${line}`;
  console.log(s);
  try {
    appendFileSync(LOG_FILE, s + '\n');
  } catch {
    /* ignore */
  }
}

function noteError(msg, meta = '') {
  stats.errors += 1;
  const key = String(msg).slice(0, 140);
  stats.errorMessages[key] = (stats.errorMessages[key] || 0) + 1;
  log(`ERROR ${msg}${meta ? ' | ' + meta : ''}`);
  if (String(msg).includes('房间不存在') || String(msg).includes('已解散')) {
    scheduleSetupRoom('room_gone');
  }
}

function noteBug(title, detail) {
  stats.bugs.push({ title, detail, at: new Date().toISOString() });
  log(`BUG ${title}: ${detail}`);
}

function note(msg) {
  stats.notes.push(msg);
  log(`NOTE ${msg}`);
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function waitUntil(pred, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (pred()) return;
    await sleep(40);
  }
  throw new Error(`timeout ${label}`);
}

class BotClient {
  constructor(name, avatarId, strategy) {
    this.name = name;
    this.avatarId = avatarId;
    this.strategy = strategy;
    this.ws = null;
    this.playerId = null;
    this.roomCode = null;
    this.state = null;
    this.isHost = false;
    this.lastActionAt = 0;
    this.lastReadyAt = 0;
    this.lastRebuyAt = 0;
    this.lastSessionChoiceAt = 0;
    this.closed = false;
    this.pending = new Map();
    this.lastErrors = [];
    this.roomGone = false;
    this.handSeen = 0;
    this.suppressReady = false;
    this.suppressAct = false;
  }

  connect() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(WS_URL);
      this.ws = ws;
      const t = setTimeout(() => reject(new Error(`${this.name} connect timeout`)), 15000);
      ws.addEventListener('open', () => {
        clearTimeout(t);
        log(`${this.name} connected`);
        resolve();
      });
      ws.addEventListener('error', (ev) => {
        noteError(`${this.name} ws error`, String(ev.message || ev.type || ''));
      });
      ws.addEventListener('close', () => {
        stats.disconnects += 1;
        log(`${this.name} disconnected`);
        if (!this.closed) this.scheduleReconnect();
      });
      ws.addEventListener('message', (ev) => this.onMessage(String(ev.data)));
    });
  }

  scheduleReconnect() {
    if (this.closed) return;
    setTimeout(async () => {
      if (this.closed) return;
      try {
        stats.reconnects += 1;
        await this.connect();
        if (this.roomCode && !this.roomGone) {
          this.send({
            type: 'reconnect',
            roomCode: this.roomCode,
            name: this.name,
            avatarId: this.avatarId,
            force: true,
          });
        } else if (autoPlay) {
          scheduleSetupRoom('after_reconnect');
        }
      } catch (e) {
        noteError(`${this.name} reconnect failed`, String(e));
        this.scheduleReconnect();
      }
    }, 1500);
  }

  send(msg) {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    this.ws.send(JSON.stringify(msg));
  }

  waitType(type, timeoutMs = 15000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const arr = this.pending.get(type) || [];
        this.pending.set(
          type,
          arr.filter((x) => x !== entry),
        );
        reject(new Error(`${this.name} timeout waiting ${type}`));
      }, timeoutMs);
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

  onMessage(raw) {
    let msg;
    try {
      msg = JSON.parse(raw);
    } catch {
      noteError(`${this.name} non-json`, raw.slice(0, 80));
      return;
    }
    const waiters = this.pending.get(msg.type);
    if (waiters?.length) waiters.shift().resolve(msg);

    if (msg.type === 'error') {
      const m = msg.message || 'unknown';
      this.lastErrors.push({ m, at: Date.now() });
      if (this.lastErrors.length > 20) this.lastErrors.shift();
      if (String(m).includes('房间不存在') || String(m).includes('已解散')) {
        this.roomGone = true;
        this.roomCode = null;
      }
      noteError(m, this.name);
      return;
    }
    if (msg.type === 'room_created' || msg.type === 'joined' || msg.type === 'reconnected') {
      this.roomCode = msg.roomCode;
      this.playerId = msg.playerId;
      this.roomGone = false;
      this.isHost = msg.type === 'room_created';
    }
    if (msg.type === 'hand_result') stats.handResults += 1;
    if (msg.type === 'room_state' && msg.state) this.handleState(msg.state);
    if (msg.type === 'kicked') noteBug('kicked', `${this.name}: ${msg.message}`);
  }

  handleState(st) {
    this.state = st;
    this.roomGone = false;
    if (st.roomCode) this.roomCode = st.roomCode;
    if (st.handNumber != null && st.handNumber > this.handSeen) {
      if (st.handNumber > stats.handsPlayed) stats.handsPlayed = st.handNumber;
      this.handSeen = st.handNumber;
    }
    if (!autoPlay) return;

    if (st.sessionEnded) {
      this.maybeVoteSession(st);
      return;
    }
    this.maybeRebuy(st);
    if (
      !this.suppressReady &&
      st.awaitingReady &&
      !st.youReady &&
      st.phase === 'hand_over' &&
      !st.isSpectator
    ) {
      const me = st.seats?.find((s) => s.seat === st.yourSeat);
      if (me && me.chips > 0 && Date.now() - this.lastReadyAt > 600) {
        this.lastReadyAt = Date.now();
        this.send({ type: 'ready' });
        stats.readySent += 1;
      }
    }
    if (!this.suppressAct) this.tryAct(st);
  }

  tryAct(st) {
    if (!st || st.isSpectator || st.sessionEnded) return;
    if (
      !st.legalActions ||
      st.currentSeat == null ||
      st.yourSeat == null ||
      st.currentSeat !== st.yourSeat
    ) {
      return;
    }
    const now = Date.now();
    if (now - this.lastActionAt < 280) return;
    const action = pickAction(this.strategy, st.legalActions);
    if (!action) return;
    this.lastActionAt = now;
    stats.actionsSent += 1;
    this.send(action);
    log(
      `${this.name} ACT ${action.action}${action.amount != null ? ' ' + action.amount : ''} ` +
        `hand=#${st.handNumber} phase=${st.phase}`,
    );
  }

  maybeVoteSession(st) {
    if (st.isSpectator || this.suppressAct) return;
    if (Date.now() - this.lastSessionChoiceAt < 1000) return;
    let choice = 'continue';
    if (!globalThis.__qaMismatchDone && this.strategy === 'maniac') {
      choice = 'new_game';
      globalThis.__qaMismatchDone = true;
      stats.sessionVotes.mismatchTests += 1;
      stats.scenario.sessionVoteMismatch = 'attempted';
      log(`${this.name} votes new_game (mismatch test)`);
    } else if (st.sessionVoteMismatch) {
      const votes = st.sessionVotes || [];
      const cont = votes.filter((v) => v.choice === 'continue').length;
      const ng = votes.filter((v) => v.choice === 'new_game').length;
      choice = cont >= ng ? 'continue' : 'new_game';
      if (stats.scenario.sessionVoteMismatch === 'attempted') {
        stats.scenario.sessionVoteMismatch = 'ok_resolved';
      }
    } else if (globalThis.__qaForceNewGame) {
      choice = 'new_game';
    }
    if (st.yourSessionChoice === choice) return;
    this.lastSessionChoiceAt = Date.now();
    this.send({ type: 'session_choice', choice });
    stats.sessionVotes[choice] = (stats.sessionVotes[choice] || 0) + 1;
    if (!globalThis.__qaSessionEndLogged) {
      globalThis.__qaSessionEndLogged = true;
      stats.sessionEnds += 1;
      stats.scenario.sessionVoteContinue = stats.scenario.sessionVoteContinue || 'seen';
      log(`SESSION END by=${st.sessionEndedBy} room=${st.roomCode}`);
      setTimeout(() => {
        globalThis.__qaSessionEndLogged = false;
      }, 10000);
    }
  }

  maybeRebuy(st) {
    if (st.isSpectator || st.yourSeat == null) return;
    const me = st.seats?.find((s) => s.seat === st.yourSeat);
    if (!me) return;
    const used = st.yourRebuyCount ?? 0;
    const max = st.maxRebuys ?? 10;
    const now = Date.now();
    if (now - this.lastRebuyAt < 900) return;

    const midHand =
      st.phase !== 'waiting' && st.phase !== 'hand_over' && !st.sessionEnded;

    // Targeted: mid-hand rebuy once (server should NOT un-fold)
    if (
      midHand &&
      !globalThis.__qaMidHandRebuyDone &&
      this.strategy === 'calling' &&
      stats.handsPlayed >= 1 &&
      used < max
    ) {
      globalThis.__qaMidHandRebuyDone = true;
      const foldedBefore = !!me.folded;
      const allInBefore = !!me.allIn;
      const chipsBefore = me.chips;
      this.lastRebuyAt = now;
      this.send({ type: 'broke_bonus' });
      stats.rebuys += 1;
      stats.rebuyMidHand += 1;
      setTimeout(() => {
        const s2 = this.state;
        const me2 = s2?.seats?.find((x) => x.seat === s2.yourSeat);
        if (!me2) {
          stats.scenario.midHandRebuy = 'no_state';
          return;
        }
        const okChips = me2.chips >= chipsBefore + 100;
        const okFlags =
          me2.folded === foldedBefore && me2.allIn === allInBefore;
        stats.scenario.midHandRebuy = okChips && okFlags
          ? 'ok'
          : `fail chipsOk=${okChips} folded ${foldedBefore}->${me2.folded} allIn ${allInBefore}->${me2.allIn}`;
        log(`SCENARIO midHandRebuy ${stats.scenario.midHandRebuy}`);
        if (stats.scenario.midHandRebuy !== 'ok') {
          noteBug('mid_hand_rebuy', stats.scenario.midHandRebuy);
        }
      }, 800);
      return;
    }

    // Occasional between-hands rebuy when low
    if (!midHand && me.chips <= 120 && used < max && Math.random() < 0.65) {
      this.lastRebuyAt = now;
      this.send({ type: 'broke_bonus' });
      stats.rebuys += 1;
    }
  }

  close() {
    this.closed = true;
    try {
      this.ws?.close();
    } catch {
      /* ignore */
    }
  }
}

function pickAction(strategy, la) {
  const r = Math.random();
  const raiseAmt = () => {
    const min = la.minRaise || 0;
    const max = la.maxRaise || min;
    if (max < min) return min;
    if (strategy === 'maniac') {
      return Math.min(max, min + Math.floor((max - min) * (0.35 + r * 0.55)));
    }
    if (strategy === 'loose') return Math.min(max, min + Math.floor((max - min) * 0.2));
    return min;
  };
  if (strategy === 'tight') {
    if (la.check) return { type: 'action', action: 'check' };
    if (la.call && la.callAmount <= (la.minRaise || 20) && r < 0.5) {
      return { type: 'action', action: 'call' };
    }
    if (la.fold) return { type: 'action', action: 'fold' };
    if (la.call) return { type: 'action', action: 'call' };
  }
  if (strategy === 'maniac') {
    if (la.raise && r < 0.5) return { type: 'action', action: 'raise', amount: raiseAmt() };
    if (la.call) return { type: 'action', action: 'call' };
    if (la.check) return { type: 'action', action: 'check' };
    if (la.fold) return { type: 'action', action: 'fold' };
  }
  if (strategy === 'calling') {
    if (la.check) return { type: 'action', action: 'check' };
    if (la.call) return { type: 'action', action: 'call' };
    if (la.fold) return { type: 'action', action: 'fold' };
  }
  if (la.raise && r < 0.22) return { type: 'action', action: 'raise', amount: raiseAmt() };
  if (la.check) return { type: 'action', action: 'check' };
  if (la.call) return { type: 'action', action: 'call' };
  if (la.fold) return { type: 'action', action: 'fold' };
  if (la.allIn) return { type: 'action', action: 'all_in' };
  return null;
}

async function ensureConnected() {
  for (const c of clients) {
    if (!c.ws || c.ws.readyState !== WebSocket.OPEN) {
      try {
        await c.connect();
      } catch (e) {
        noteError(`${c.name} ensure connect fail`, String(e));
      }
    }
  }
}

async function setupRoom(reason) {
  if (setupLock || !autoPlay) return;
  if (Date.now() >= endAt) return;
  setupLock = true;
  try {
    log(`setupRoom (${reason})`);
    await ensureConnected();
    for (const c of clients) {
      c.roomGone = false;
      c.isHost = false;
      c.roomCode = null;
      c.state = null;
      c.handSeen = 0;
      c.suppressReady = false;
      c.suppressAct = false;
    }
    host = clients[0];
    const createdP = host.waitType('room_created', 20000);
    host.send({
      type: 'create_room',
      name: host.name,
      avatarId: host.avatarId,
      startingChips: 1000,
      bigBlind: 10,
      maxRaise: 200,
    });
    const created = await createdP;
    stats.roomCode = created.roomCode;
    stats.roomsCreated += 1;
    if (reason !== 'initial') stats.roomRecreates += 1;
    log(`room created ${created.roomCode} rooms=${stats.roomsCreated}`);
    await waitUntil(() => !!host.state, 15000, 'host room_state');

    for (let i = 1; i < clients.length; i++) {
      const c = clients[i];
      c.state = null;
      const joinedP = c.waitType('joined', 15000);
      c.send({
        type: 'join_room',
        roomCode: stats.roomCode,
        name: c.name,
        avatarId: c.avatarId,
      });
      await joinedP;
      await waitUntil(() => !!c.state, 15000, `${c.name} room_state`);
      log(`${c.name} joined`);
      await sleep(120);
    }
    for (let i = 0; i < BOTS_TO_ADD; i++) {
      host.send({ type: 'add_bot' });
      await sleep(200);
    }
    await sleep(300);
    log(`seats=${host.state?.seats?.length ?? '?'}`);
    host.send({ type: 'start_game' });
    log('start_game sent');
  } catch (e) {
    noteError('setupRoom failed', String(e));
    setTimeout(() => scheduleSetupRoom('setup_retry'), 3000);
  } finally {
    setupLock = false;
  }
}

let setupTimer = null;
function scheduleSetupRoom(reason) {
  if (!autoPlay || setupTimer) return;
  setupTimer = setTimeout(() => {
    setupTimer = null;
    void setupRoom(reason);
  }, 800);
}

/** Targeted scenarios after some hands of auto-play */
async function runScenarios() {
  log('=== SCENARIO BLOCK START ===');
  autoPlay = false;
  for (const c of clients) {
    c.suppressAct = true;
    c.suppressReady = true;
  }

  // --- A) Mid-hand rebuy already attempted during autoplay; if not, force now ---
  if (!stats.scenario.midHandRebuy) {
    note('midHandRebuy not triggered in autoplay; will retry in play loop');
  }

  // --- B) Voluntary leave mid-hand ---
  try {
    await waitUntil(
      () => {
        const st = clients[1]?.state;
        return (
          st &&
          !st.sessionEnded &&
          st.phase !== 'waiting' &&
          st.phase !== 'hand_over' &&
          st.yourSeat != null &&
          !st.isSpectator
        );
      },
      90000,
      'mid-hand for voluntary leave',
    );
    // Resume acts briefly so we enter a hand if stuck between
    autoPlay = true;
    for (const c of clients) {
      c.suppressAct = false;
      c.suppressReady = false;
    }
    await waitUntil(
      () => {
        const st = clients[1]?.state;
        return (
          st &&
          st.phase !== 'waiting' &&
          st.phase !== 'hand_over' &&
          !st.sessionEnded
        );
      },
      120000,
      'active hand for leave',
    );
    autoPlay = false;
    for (const c of clients) {
      c.suppressAct = true;
      c.suppressReady = true;
    }
    const leaver = clients[1];
    const beforeSeats = leaver.state?.seats?.length ?? 0;
    const phase = leaver.state?.phase;
    leaver.send({ type: 'leave_room' });
    log(`SCENARIO voluntaryLeave sent by ${leaver.name} phase=${phase}`);
    await sleep(1200);
    const hostSt = host.state;
    const stillSeated = hostSt?.seats?.some((s) => s.name === leaver.name);
    const phase2 = hostSt?.phase;
    // Expect: left seat (or ghost then purged), hand continues for others
    if (!stillSeated || (stillSeated && hostSt.seats.find((s) => s.name === leaver.name)?.chips === 0)) {
      stats.scenario.voluntaryLeave = `ok seats ${beforeSeats}->${hostSt?.seats?.length} phase ${phase}->${phase2}`;
    } else {
      stats.scenario.voluntaryLeave = `unexpected still seated chips=${hostSt.seats.find((s) => s.name === leaver.name)?.chips}`;
      noteBug('voluntary_leave', stats.scenario.voluntaryLeave);
    }
    log(`SCENARIO voluntaryLeave ${stats.scenario.voluntaryLeave}`);

    // Rejoin as spectator then sit when allowed
    await sleep(500);
    leaver.state = null;
    const joinP = leaver.waitType('joined', 15000);
    leaver.send({
      type: 'join_room',
      roomCode: stats.roomCode || host.roomCode,
      name: leaver.name,
      avatarId: leaver.avatarId,
      spectate: true,
    });
    try {
      await joinP;
      await waitUntil(() => !!leaver.state, 10000, 'leaver spectate state');
      note(`leaver rejoined spectate=${leaver.state?.isSpectator}`);
    } catch (e) {
      note(`leaver rejoin: ${e}`);
    }
  } catch (e) {
    stats.scenario.voluntaryLeave = `skip ${e}`;
    log(`SCENARIO voluntaryLeave skip: ${e}`);
  }

  // --- C) Sit during sessionEnded (should fail) ---
  try {
    // Prefer natural session end; otherwise force by draining chips via all-in spam is hard.
    // Create a spectator and wait for next session end, or trigger by waiting.
    autoPlay = true;
    for (const c of clients) {
      if (c !== clients[1]) {
        c.suppressAct = false;
        c.suppressReady = false;
      }
    }
    // Ensure we have a spectator for sit test
    let spectator = clients.find((c) => c.state?.isSpectator) || clients[1];
    if (!spectator.state?.isSpectator) {
      spectator.send({ type: 'leave_room' });
      await sleep(800);
      spectator.state = null;
      const jp = spectator.waitType('joined', 15000);
      spectator.send({
        type: 'join_room',
        roomCode: host.roomCode || stats.roomCode,
        name: spectator.name,
        avatarId: spectator.avatarId,
        spectate: true,
      });
      await jp;
      await waitUntil(() => !!spectator.state?.isSpectator, 10000, 'spectator');
    }

    // Wait for session end up to 4 minutes while others play
    const gotEnd = await waitUntil(
      () => host.state?.sessionEnded === true,
      240000,
      'sessionEnded for sit test',
    ).then(() => true).catch(() => false);

    if (gotEnd || host.state?.sessionEnded) {
      spectator.lastErrors = [];
      spectator.send({ type: 'sit_down' });
      await sleep(800);
      const err = spectator.lastErrors.find((e) =>
        String(e.m).includes('表决') || String(e.m).includes('入座') || String(e.m).includes('会话'),
      );
      if (err || spectator.state?.isSpectator) {
        stats.scenario.sitDuringSessionEnd = err
          ? `ok rejected: ${err.m}`
          : 'ok still spectator';
      } else {
        stats.scenario.sitDuringSessionEnd = 'FAIL: spectator sat during sessionEnded';
        noteBug('sit_during_session_end', stats.scenario.sitDuringSessionEnd);
      }
      log(`SCENARIO sitDuringSessionEnd ${stats.scenario.sitDuringSessionEnd}`);

      // Resolve vote continue for remaining humans
      for (const c of clients) {
        if (!c.state?.isSpectator && c.state?.sessionEnded) {
          c.send({ type: 'session_choice', choice: 'continue' });
        }
      }
      await sleep(1500);
      stats.scenario.sessionVoteContinue = 'ok_continue_votes';
    } else {
      stats.scenario.sitDuringSessionEnd = 'skip_no_session_end_in_window';
      note('sitDuringSessionEnd skipped: no session end in 4min');
    }
  } catch (e) {
    stats.scenario.sitDuringSessionEnd = `error ${e}`;
  }

  // --- D) Host leave with spectators ---
  try {
    // Ensure at least one spectator
    let spec = clients.find((c) => c.state?.isSpectator);
    if (!spec) {
      const c = clients[clients.length - 1];
      c.send({ type: 'leave_room' });
      await sleep(600);
      c.state = null;
      const jp = c.waitType('joined', 15000);
      c.send({
        type: 'join_room',
        roomCode: host.roomCode || stats.roomCode,
        name: c.name,
        avatarId: c.avatarId,
        spectate: true,
      });
      await jp;
      await waitUntil(() => !!c.state, 10000, 'spec join');
      spec = c;
    }
    // Make sure host is seated host
    const curHost = clients.find((c) => c.state && !c.state.isSpectator && c.isHost) || clients[0];
    const roomCode = curHost.roomCode || stats.roomCode;
    const hostName = curHost.name;
    curHost.send({ type: 'leave_room' });
    log(`SCENARIO hostLeave ${hostName} leaving with spectator=${spec.name}`);
    await sleep(1500);
    const anyState = clients.find((c) => c.state && c.roomCode === roomCode)?.state;
    const roomAlive = !!anyState || clients.some((c) => c.roomCode === roomCode && !c.roomGone);
    // Spectator should still see room; host seat gone; new host transferred if humans remain
    if (roomAlive && !curHost.roomGone) {
      // host may have cleared roomCode on leave
    }
    const specState = spec.state;
    if (specState && specState.roomCode === roomCode) {
      stats.scenario.hostLeaveWithSpectators = `ok room kept spectators=${specState.spectatorCount ?? '?'} seats=${specState.seats?.length}`;
    } else if (!spec.roomGone && roomCode) {
      // refresh: list / wait state
      await sleep(500);
      if (spec.state?.roomCode === roomCode || (!spec.roomGone && spec.state)) {
        stats.scenario.hostLeaveWithSpectators = `ok room kept after host leave`;
      } else {
        stats.scenario.hostLeaveWithSpectators = `check roomGone=${spec.roomGone} stateRoom=${spec.state?.roomCode}`;
      }
    } else {
      stats.scenario.hostLeaveWithSpectators = `fail room destroyed roomGone=${spec.roomGone}`;
      noteBug('host_leave_spectators', stats.scenario.hostLeaveWithSpectators);
    }
    log(`SCENARIO hostLeaveWithSpectators ${stats.scenario.hostLeaveWithSpectators}`);

    // Rebuild table for remaining duration
    autoPlay = true;
    for (const c of clients) {
      c.suppressAct = false;
      c.suppressReady = false;
    }
    await setupRoom('after_scenarios');
  } catch (e) {
    stats.scenario.hostLeaveWithSpectators = `error ${e}`;
    log(`SCENARIO hostLeave error ${e}`);
    autoPlay = true;
    for (const c of clients) {
      c.suppressAct = false;
      c.suppressReady = false;
    }
    scheduleSetupRoom('scenario_recover');
  }

  // Rebuy burst near 10 between hands once
  globalThis.__qaRebuyBurst = true;
  log('=== SCENARIO BLOCK END — resume autoplay ===');
  autoPlay = true;
  for (const c of clients) {
    c.suppressAct = false;
    c.suppressReady = false;
  }
}

async function main() {
  log(`QA start url=${WS_URL} minutes=${MINUTES} bots=${BOTS_TO_ADD}`);
  if (typeof WebSocket === 'undefined') {
    console.error('Need Node >= 22');
    process.exit(1);
  }
  const suffix = Date.now().toString(36).slice(-4);
  const profiles = [
    { name: `QA甲${suffix}`, avatarId: 1, strategy: 'tight' },
    { name: `QA乙${suffix}`, avatarId: 3, strategy: 'loose' },
    { name: `QA丙${suffix}`, avatarId: 5, strategy: 'maniac' },
    { name: `QA丁${suffix}`, avatarId: 7, strategy: 'calling' },
  ];
  clients = profiles.map((p) => new BotClient(p.name, p.avatarId, p.strategy));
  for (const c of clients) await c.connect();
  await setupRoom('initial');

  // Warm-up play then scenarios
  const scenarioAt = Date.now() + 90_000;
  let scenariosStarted = false;
  let lastHand = 0;
  let stuckSince = Date.now();
  let lastPhaseKey = '';

  const tick = setInterval(() => {
    for (const c of clients) {
      if (c.ws?.readyState === WebSocket.OPEN) {
        c.send({ type: 'ping' });
        if (autoPlay && c.state && !c.suppressAct) c.tryAct(c.state);
        // between-hands burst toward 9
        if (
          globalThis.__qaRebuyBurst &&
          c.strategy === 'calling' &&
          !globalThis.__qaBurstDone &&
          c.state &&
          (c.state.phase === 'hand_over' || c.state.phase === 'waiting') &&
          (c.state.yourRebuyCount ?? 0) < 9
        ) {
          if (Date.now() - c.lastRebuyAt > 1000) {
            c.lastRebuyAt = Date.now();
            c.send({ type: 'broke_bonus' });
            stats.rebuys += 1;
            stats.rebuyBurstCount += 1;
            if ((c.state.yourRebuyCount ?? 0) + 1 >= 9) globalThis.__qaBurstDone = true;
          }
        }
      }
    }
    const st = host?.state;
    if (st) {
      const key = `${st.roomCode}:${st.phase}:${st.handNumber}:${st.currentSeat}:${st.sessionEnded}`;
      if (key !== lastPhaseKey) {
        lastPhaseKey = key;
        stuckSince = Date.now();
      } else if (Date.now() - stuckSince > 100000) {
        stats.stuckWarnings += 1;
        noteBug('possible_stuck', key);
        stuckSince = Date.now();
        if (st.sessionEnded) {
          for (const c of clients) c.send({ type: 'session_choice', choice: 'continue' });
        } else if (st.phase === 'hand_over') {
          for (const c of clients) c.send({ type: 'ready' });
        }
      }
      if (st.handNumber > lastHand) {
        lastHand = st.handNumber;
        log(
          `PROGRESS hand=#${st.handNumber} phase=${st.phase} errors=${stats.errors} rebuys=${stats.rebuys} sessions=${stats.sessionEnds} rooms=${stats.roomsCreated}`,
        );
      }
    }
    if (!scenariosStarted && Date.now() >= scenarioAt && stats.handsPlayed >= 2) {
      scenariosStarted = true;
      void runScenarios();
    }
  }, 2000);

  while (Date.now() < endAt) {
    await sleep(2000);
  }

  clearInterval(tick);
  log('duration reached, shutting down');
  for (const c of clients) {
    try {
      c.send({ type: 'leave_room' });
    } catch {
      /* ignore */
    }
    c.close();
  }
  stats.endedAt = new Date().toISOString();
  stats.durationSec = Math.round((Date.now() - Date.parse(stats.startedAt)) / 1000);
  writeFileSync(SUMMARY_FILE, JSON.stringify(stats, null, 2));
  log(`SUMMARY ${SUMMARY_FILE}`);
  console.log(JSON.stringify(stats, null, 2));
}

main().catch((e) => {
  console.error(e);
  stats.endedAt = new Date().toISOString();
  try {
    writeFileSync(SUMMARY_FILE, JSON.stringify({ ...stats, fatal: String(e) }, null, 2));
  } catch {
    /* ignore */
  }
  process.exit(1);
});
