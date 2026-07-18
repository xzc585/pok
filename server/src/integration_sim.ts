/**
 * Headless simulation: create room, add bots, play several actions.
 * Run: npx tsx src/integration_sim.ts
 */
import { WebSocket } from 'ws';

const PORT = Number(process.env.PORT || 8080);
const URL = `ws://127.0.0.1:${PORT}/ws`;

function connect(): Promise<WebSocket> {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(URL);
    ws.on('open', () => resolve(ws));
    ws.on('error', reject);
  });
}

function send(ws: WebSocket, msg: unknown) {
  ws.send(JSON.stringify(msg));
}

function waitFor(
  ws: WebSocket,
  pred: (data: Record<string, unknown>) => boolean,
  timeoutMs = 10000
): Promise<Record<string, unknown>> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('timeout')), timeoutMs);
    const onMsg = (raw: WebSocket.RawData) => {
      const data = JSON.parse(String(raw)) as Record<string, unknown>;
      if (pred(data)) {
        clearTimeout(timer);
        ws.off('message', onMsg);
        resolve(data);
      }
    };
    ws.on('message', onMsg);
  });
}

async function main() {
  const ws = await connect();
  console.log('connected');

  send(ws, { type: 'create_room', name: '测试员' });
  const created = await waitFor(ws, (d) => d.type === 'room_created');
  console.log('room', created.roomCode);

  let state = await waitFor(ws, (d) => d.type === 'room_state');
  send(ws, { type: 'add_bot' });
  state = await waitFor(ws, (d) => d.type === 'room_state');
  send(ws, { type: 'add_bot' });
  state = await waitFor(
    ws,
    (d) =>
      d.type === 'room_state' &&
      ((d.state as { seats: unknown[] }).seats?.length ?? 0) >= 3
  );
  console.log('seats', (state.state as { seats: unknown[] }).seats.length);

  send(ws, { type: 'start_game' });

  // Play until hand_over or 40 actions
  for (let i = 0; i < 40; i++) {
    const msg = await waitFor(
      ws,
      (d) => d.type === 'room_state' || d.type === 'hand_result',
      15000
    );
    if (msg.type === 'hand_result') {
      console.log('hand_result', JSON.stringify(msg.result));
      console.log('SIMULATION OK');
      ws.close();
      process.exit(0);
    }
    const st = msg.state as {
      phase: string;
      legalActions: {
        check?: boolean;
        call?: boolean;
        fold?: boolean;
      } | null;
      currentSeat: number | null;
      yourSeat: number | null;
    };
    console.log('phase', st.phase, 'current', st.currentSeat, 'you', st.yourSeat);
    if (st.phase === 'hand_over') {
      console.log('SIMULATION OK (hand_over)');
      ws.close();
      process.exit(0);
    }
    if (st.legalActions && st.currentSeat === st.yourSeat) {
      if (st.legalActions.check) send(ws, { type: 'action', action: 'check' });
      else if (st.legalActions.call) send(ws, { type: 'action', action: 'call' });
      else send(ws, { type: 'action', action: 'fold' });
    }
  }
  console.error('SIMULATION FAILED: no hand result');
  process.exit(1);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
