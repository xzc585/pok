import { WebSocket } from 'ws';
import { v4 as uuidv4 } from 'uuid';
import type {
  ChatMessage,
  ClientMessage,
  LegalActions,
  PropType,
  PublicSeat,
  RankingEntry,
  RoomListItem,
  RoomSettings,
  RoomStatePayload,
  ServerMessage,
  SessionEndChoice,
  SessionEndVote,
} from '../protocol.js';
import {
  AVATAR_COUNT,
  DEFAULT_BIG_BLIND,
  DEFAULT_MAX_RAISE,
  DEFAULT_STARTING_CHIPS,
  MAX_REBUYS_PER_SESSION,
  MAX_SEATS,
  PROP_TYPES,
} from '../protocol.js';
import {
  PokerEngine,
  type SeatPlayer,
} from '../game/PokerEngine.js';
import { decideBotAction } from '../bot/BotAI.js';
import { saveAvatarBase64 } from '../avatarStore.js';

interface ClientConn {
  id: string;
  ws: WebSocket;
  name: string;
  avatarId: number;
  roomCode: string | null;
  pendingAvatarUrl: string | null;
  micOn: boolean;
  /** 在房间内但未入座 */
  spectating: boolean;
  /** 上次补筹时间，防连点 */
  lastRebuyAt: number;
}

interface LifetimeRec {
  name: string;
  avatarId: number;
  totalBuyIn: number;
  cashOut: number;
  isBot: boolean;
}

interface Room {
  code: string;
  hostId: string;
  engine: PokerEngine;
  settings: RoomSettings;
  seatByPlayer: Map<string, number>;
  tokenBySeat: Map<number, string>;
  /** clientId -> 观战信息 */
  spectators: Map<string, { name: string; avatarId: number }>;
  /** 按昵称累计的房间生涯战绩（离开不清除） */
  lifetime: Map<string, LifetimeRec>;
  chat: ChatMessage[];
  botTimers: NodeJS.Timeout[];
  nextHandTimer: NodeJS.Timeout | null;
  /** 由行动轮次持有。断线和回座均不改变该轮的时限。 */
  actionClock: { timer: NodeJS.Timeout; deadline: number; durationMs: number } | null;
  /** seat -> timer to remove disconnected player in waiting */
  disconnectTimers: Map<number, NodeJS.Timeout>;
  /** 局间准备座位 */
  readySeats: Set<number>;
  /** 断线玩家自动准备定时器 */
  autoReadyTimer: NodeJS.Timeout | null;
  /** 全员离线后的销毁定时器 */
  emptyOnlineTimer: NodeJS.Timeout | null;
  /**
   * 会话是否因真人筹码归零而结束（表决阶段）。
   * 补筹次数作用域：直到全员一致「开新一局」才清零。
   */
  sessionEnded: boolean;
  /** 触发会话结束的真人昵称 */
  sessionEndedBy: string | null;
  /** seat → 会话结束表决（仅真人；可改选） */
  sessionVotes: Map<number, SessionEndChoice>;
  /** 全员已选但选择不一致 */
  sessionVoteMismatch: boolean;
  /** 断线真人自动投「继续」的定时器 */
  sessionVoteTimer: NodeJS.Timeout | null;
  /** 昵称 → 本会话补筹次数（初始买入不计；新局清零） */
  rebuyCountByName: Map<string, number>;
  /**
   * 局中主动离席、已兑现筹码的座位（幽灵席）。
   * 不计入 hasBrokeHuman，本手结束后清除。
   */
  leftMidHand: Set<number>;
}

const ACTION_TIMEOUT_MS = 30_000;
const ACTION_TIMEOUT_DISC_MS = 8_000;

const BOT_NAMES = [
  '资本家',
  '土豪',
  '庄家',
  '投资人',
  '大亨',
];

// Blind levels are derived from the hand number so returning to a table never
// restarts a level. Only the explicit 20-hand game has rising blinds.
function settingsAt(room: Room, hand = room.engine.handNumber): RoomSettings {
  const settings = room.settings;
  const roundHands = settings.roundHands || 0;
  if (!roundHands) return settings;
  const roundHand = hand > 0 ? (hand - 1) % roundHands + 1 : 0;
  const base = settings.bigBlind;
  const blindAt = (index: number) => roundHands === 20
    ? Math.min(settings.maxRaise, 5000, base * (1 + Math.floor(index / 5))) : base;
  const bigBlind = blindAt(Math.max(0, roundHand - 1));
  return { ...settings, roundHand, baseBigBlind: base, bigBlind,
    smallBlind: Math.floor(bigBlind / 2), nextBigBlind: blindAt(roundHand % roundHands) };
}
const RECONNECT_GRACE_MS = 5 * 60 * 1000;
/** 所有真人都不在线持续此时长后销毁房间 */
const EMPTY_ONLINE_DESTROY_MS = 5 * 60 * 1000;
const MAX_CHAT = 80;
const MAX_CHAT_LEN = 60;
/** 单片语音 base64 上限（约 48KB 原始） */
const MAX_VOICE_B64 = 96_000;

function clampInt(n: unknown, min: number, max: number, fallback: number): number {
  const v = typeof n === 'number' ? n : Number(n);
  if (!Number.isFinite(v)) return fallback;
  return Math.min(max, Math.max(min, Math.floor(v)));
}

function normalizeAvatar(id: unknown): number {
  return clampInt(id, 0, AVATAR_COUNT - 1, Math.floor(Math.random() * AVATAR_COUNT));
}

export class RoomManager {
  private rooms = new Map<string, Room>();
  private clients = new Map<WebSocket, ClientConn>();

  attach(ws: WebSocket): void {
    const client: ClientConn = {
      id: uuidv4(),
      ws,
      name: '',
      avatarId: Math.floor(Math.random() * AVATAR_COUNT),
      roomCode: null,
      pendingAvatarUrl: null,
      micOn: false,
      spectating: false,
      lastRebuyAt: 0,
    };
    this.clients.set(ws, client);

    ws.on('message', (raw) => {
      try {
        const msg = JSON.parse(String(raw)) as ClientMessage;
        this.handleMessage(client, msg);
      } catch {
        this.send(client, { type: 'error', message: '无效消息' });
      }
    });

    ws.on('close', () => {
      this.onDisconnect(client);
      this.clients.delete(ws);
    });
  }

  private send(client: ClientConn, msg: ServerMessage): void {
    if (client.ws.readyState === WebSocket.OPEN) {
      client.ws.send(JSON.stringify(msg));
    }
  }

  private broadcastAll(room: Room): void {
    for (const [, client] of this.clients) {
      if (client.roomCode !== room.code) continue;
      this.send(client, { type: 'room_state', state: this.buildState(room, client.id) });
    }
  }

  private handleMessage(client: ClientConn, msg: ClientMessage): void {
    switch (msg.type) {
      case 'ping':
        this.send(client, { type: 'pong' });
        break;
      case 'create_room':
        this.createRoom(client, msg);
        break;
      case 'join_room':
        this.joinRoom(
          client,
          msg.roomCode,
          msg.name,
          msg.avatarId,
          !!msg.spectate,
        );
        break;
      case 'spectate_room':
        this.joinRoom(
          client,
          msg.roomCode,
          msg.name,
          msg.avatarId,
          true,
        );
        break;
      case 'sit_down':
        this.sitDown(client);
        break;
      case 'reconnect':
        this.reconnect(
          client,
          msg.roomCode,
          msg.name,
          msg.avatarId,
          !!msg.force
        );
        break;
      case 'leave_room':
        this.leaveRoom(client, true);
        break;
      case 'list_rooms':
        this.listRooms(client);
        break;
      case 'add_bot':
        this.addBot(client, msg.name);
        break;
      case 'remove_bot':
        this.removeBot(client, msg.seat);
        break;
      case 'mic':
        this.setMic(client, !!msg.on);
        break;
      case 'voice_chunk':
        this.relayVoiceChunk(client, msg.data, msg.mime);
        break;
      case 'start_game':
        this.startGame(client);
        break;
      case 'ready':
        this.playerReady(client);
        break;
      case 'session_choice':
        this.sessionChoice(client, msg.choice);
        break;
      case 'action':
        this.playerAction(client, msg.action, msg.amount);
        break;
      case 'set_avatar':
        this.setAvatar(client, msg.avatarId);
        break;
      case 'upload_avatar':
        this.uploadAvatar(client, msg.data, msg.mime);
        break;
      case 'chat':
        this.chat(client, msg.text, msg.voice);
        break;
      case 'throw_prop':
        this.throwProp(client, msg.toSeat, msg.prop);
        break;
      case 'broke_bonus':
        this.brokeBonus(client);
        break;
      default:
        this.send(client, { type: 'error', message: '未知指令' });
    }
  }

  /** 入座真人每次补筹增加本桌起始筹码的一半，计入买入。 */
  private brokeBonus(client: ClientConn): void {
    const room = client.roomCode ? this.rooms.get(client.roomCode) : undefined;
    if (!room) {
      this.send(client, { type: 'error', message: '不在房间内' });
      return;
    }
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) {
      this.send(client, { type: 'error', message: '未入座，无法补筹' });
      return;
    }
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.isBot) {
      this.send(client, { type: 'error', message: '无效座位' });
      return;
    }
    const used = room.rebuyCountByName.get(p.name) || 0;
    if (used >= MAX_REBUYS_PER_SESSION) {
      // 破产且已达上限、又卡在局间：点补筹直接强制开新一局，避免死锁
      if (p.chips <= 0 && this.maybeForceNewGameForMaxRebuy(room)) {
        return;
      }
      this.send(client, {
        type: 'error',
        message: `每人最多补筹 ${MAX_REBUYS_PER_SESSION} 次，已达上限（可开始新局重置）`,
      });
      return;
    }
    // 简单防连点刷屏
    const now = Date.now();
    if (client.lastRebuyAt && now - client.lastRebuyAt < 800) {
      this.send(client, { type: 'error', message: '补筹太快，请稍候' });
      return;
    }
    client.lastRebuyAt = now;

    const amount = Math.max(1, Math.floor(room.settings.startingChips / 2));
    p.chips += amount;
    // 随时可补筹，但局中绝不能清 folded/allIn（否则弃牌/全下玩家会非法重回本手）
    const betweenHands =
      room.sessionEnded ||
      room.engine.phase === 'waiting' ||
      room.engine.phase === 'hand_over';
    if (betweenHands && p.chips > 0) {
      p.folded = false;
      p.allIn = false;
    }
    room.rebuyCountByName.set(p.name, used + 1);
    this.recordBuyIn(room, p.name, p.avatarId, amount, false);
    this.broadcastAll(room);
    // 已表决「继续」后的局间：补筹成功可尝试开下一手
    if (!room.sessionEnded && room.engine.phase === 'hand_over') {
      this.tryStartAfterReady(room);
    }
  }

  private createRoom(
    client: ClientConn,
    msg: Extract<ClientMessage, { type: 'create_room' }>
  ): void {
    const trimmed = (msg.name || '玩家').trim().slice(0, 12);
    if (!trimmed) {
      this.send(client, { type: 'error', message: '请输入昵称' });
      return;
    }
    if (client.roomCode) this.leaveRoom(client, true);

    const startingChips = clampInt(msg.startingChips, 100, 100000, DEFAULT_STARTING_CHIPS);
    const bigBlind = clampInt(msg.bigBlind, 2, 5000, DEFAULT_BIG_BLIND);
    const smallBlind = Math.max(1, Math.floor(bigBlind / 2));
    const maxRaise = clampInt(msg.maxRaise, bigBlind, 100000, DEFAULT_MAX_RAISE);
    const allowPreflopRaise = msg.allowPreflopRaise === true;

    const code = this.genRoomCode();
    const engine = new PokerEngine();
    engine.smallBlind = smallBlind;
    engine.bigBlind = bigBlind;
    engine.maxRaiseSize = maxRaise;
    engine.allowPreflopRaise = allowPreflopRaise;

    const settings: RoomSettings = {
      roundHands: msg.roundHands === 10 || msg.roundHands === 20 ? msg.roundHands : 0,
      startingChips,
      smallBlind,
      bigBlind,
      maxRaise,
      allowPreflopRaise,
      maxSeats: MAX_SEATS,
    };

    const token = uuidv4();
    const seat = 0;
    const avatarId = normalizeAvatar(msg.avatarId);
    const player: SeatPlayer = {
      seat,
      id: client.id,
      name: trimmed,
      avatarId,
      avatarUrl: client.pendingAvatarUrl,
      reconnectToken: token,
      isBot: false,
      chips: startingChips,
      bet: 0,
      totalBet: 0,
      folded: false,
      allIn: false,
      holeCards: [],
      connected: true,
      lastAction: null,
    };
    engine.seats.push(player);

    const room: Room = {
      code,
      hostId: client.id,
      engine,
      settings,
      seatByPlayer: new Map([[client.id, seat]]),
      tokenBySeat: new Map([[seat, token]]),
      spectators: new Map(),
      lifetime: new Map(),
      chat: [],
      botTimers: [],
      nextHandTimer: null,
      actionClock: null,
      disconnectTimers: new Map(),
      readySeats: new Set(),
      autoReadyTimer: null,
      emptyOnlineTimer: null,
      sessionEnded: false,
      sessionEndedBy: null,
      sessionVotes: new Map(),
      sessionVoteMismatch: false,
      sessionVoteTimer: null,
      rebuyCountByName: new Map(),
      leftMidHand: new Set(),
    };
    this.rooms.set(code, room);
    this.recordBuyIn(room, trimmed, avatarId, startingChips, false);
    client.name = trimmed;
    client.avatarId = avatarId;
    client.roomCode = code;
    client.spectating = false;

    this.send(client, {
      type: 'room_created',
      roomCode: code,
      playerId: client.id,
    });
    this.broadcastAll(room);
    this.refreshEmptyOnlineWatch(room);
  }

  private listRooms(client: ClientConn): void {
    const list: RoomListItem[] = [];
    for (const room of this.rooms.values()) {
      const humans = room.engine.seats.filter((s) => !s.isBot);
      const onlineCount = humans.filter((s) => s.connected).length;
      const presence = this.onlinePresenceCount(room);
      if (presence <= 0) continue; // 只展示有人在线的房间（含观战）
      const host =
        room.engine.seats.find((s) => s.id === room.hostId) ??
        humans.find((s) => s.connected) ??
        humans[0];
      const joinable =
        (room.engine.phase === 'waiting' || room.engine.phase === 'hand_over') &&
        room.engine.seats.length < MAX_SEATS;
      const current = settingsAt(room);
      list.push({
        roomCode: room.code,
        hostName: host?.name ?? '未知',
        phase: room.engine.phase,
        playerCount: room.engine.seats.length,
        onlineCount: onlineCount + room.spectators.size,
        maxSeats: MAX_SEATS,
        roundHands: current.roundHands,
        roundHand: current.roundHand,
        smallBlind: current.smallBlind,
        bigBlind: current.bigBlind,
        maxRaise: room.settings.maxRaise,
        allowPreflopRaise: room.settings.allowPreflopRaise,
        joinable,
        spectatable: true,
      });
    }
    list.sort((a, b) => a.roomCode.localeCompare(b.roomCode));
    this.send(client, { type: 'room_list', rooms: list });
  }

  private onlineHumanCount(room: Room): number {
    return room.engine.seats.filter((s) => !s.isBot && s.connected).length;
  }

  /** 座位真人 + 观战连接 */
  private onlinePresenceCount(room: Room): number {
    let n = this.onlineHumanCount(room);
    for (const id of room.spectators.keys()) {
      const c = [...this.clients.values()].find((x) => x.id === id);
      if (c && c.ws.readyState === WebSocket.OPEN) n += 1;
    }
    return n;
  }

  private ensureLifetime(
    room: Room,
    name: string,
    avatarId: number,
    isBot: boolean,
  ): LifetimeRec {
    let rec = room.lifetime.get(name);
    if (!rec) {
      rec = { name, avatarId, totalBuyIn: 0, cashOut: 0, isBot };
      room.lifetime.set(name, rec);
    } else {
      rec.avatarId = avatarId;
      rec.isBot = isBot;
    }
    return rec;
  }

  private recordBuyIn(
    room: Room,
    name: string,
    avatarId: number,
    amount: number,
    isBot: boolean,
  ): void {
    const rec = this.ensureLifetime(room, name, avatarId, isBot);
    rec.totalBuyIn += Math.max(0, amount);
  }

  private recordCashOut(room: Room, name: string, chips: number): void {
    const rec = room.lifetime.get(name);
    if (!rec) return;
    rec.cashOut += Math.max(0, chips);
  }

  private nameInUse(room: Room, name: string, exceptClientId?: string): boolean {
    if (room.engine.seats.some((s) => s.name === name)) return true;
    for (const [id, sp] of room.spectators) {
      if (exceptClientId && id === exceptClientId) continue;
      if (sp.name === name) return true;
    }
    return false;
  }

  /** 有人在线则取消销毁；全员离线则启动 5 分钟倒计时 */
  private refreshEmptyOnlineWatch(room: Room): void {
    if (!this.rooms.has(room.code)) return;
    const online = this.onlinePresenceCount(room);
    if (online > 0) {
      if (room.emptyOnlineTimer) {
        clearTimeout(room.emptyOnlineTimer);
        room.emptyOnlineTimer = null;
      }
      return;
    }
    if (room.emptyOnlineTimer) return;
    room.emptyOnlineTimer = setTimeout(() => {
      room.emptyOnlineTimer = null;
      if (!this.rooms.has(room.code)) return;
      if (this.onlinePresenceCount(room) > 0) return;
      this.destroyRoom(room);
    }, EMPTY_ONLINE_DESTROY_MS);
  }

  private joinRoom(
    client: ClientConn,
    roomCode: string,
    name: string,
    avatarId?: number,
    spectate = false,
  ): void {
    const code = (roomCode || '').trim().toUpperCase();
    const trimmed = (name || '玩家').trim().slice(0, 12);
    const room = this.rooms.get(code);
    if (!room) {
      this.send(client, { type: 'error', message: '房间不存在' });
      return;
    }
    if (!trimmed) {
      this.send(client, { type: 'error', message: '请输入昵称' });
      return;
    }

    // 同名已有座位 → 自动走重连（在线则弹顶号确认）
    // 例外：局中主动离席的幽灵席不算可重连座位，同名应走观战（本手结束后再 sit_down）
    const seated = room.engine.seats.find(
      (s) => !s.isBot && s.name === trimmed,
    );
    if (seated && !room.leftMidHand.has(seated.seat)) {
      this.reconnect(client, code, trimmed, avatarId, false);
      return;
    }

    const midHand =
      room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over';
    // 会话表决中禁止直接入座拿满栈，只能观战；离席幽灵同名也只能观战
    const wantSpectate =
      spectate || midHand || room.sessionEnded || (!!seated && room.leftMidHand.has(seated.seat));

    // 观战席同名占用
    for (const [sid, sp] of room.spectators) {
      if (sp.name === trimmed && sid !== client.id) {
        const occ = [...this.clients.values()].find((c) => c.id === sid);
        if (occ && occ.ws.readyState === WebSocket.OPEN) {
          this.send(client, {
            type: 'error',
            message: `昵称「${trimmed}」已在房内观战，请换一个昵称`,
          });
          return;
        }
      }
    }

    if (client.roomCode) this.leaveRoom(client, true);

    const av = normalizeAvatar(avatarId ?? client.avatarId);

    if (wantSpectate) {
      room.spectators.set(client.id, { name: trimmed, avatarId: av });
      client.name = trimmed;
      client.avatarId = av;
      client.roomCode = code;
      client.spectating = true;
      this.send(client, {
        type: 'joined',
        roomCode: code,
        playerId: client.id,
      });
      this.broadcastAll(room);
      this.refreshEmptyOnlineWatch(room);
      return;
    }

    if (room.engine.seats.length >= MAX_SEATS) {
      // 座位满 → 自动观战
      room.spectators.set(client.id, { name: trimmed, avatarId: av });
      client.name = trimmed;
      client.avatarId = av;
      client.roomCode = code;
      client.spectating = true;
      this.send(client, {
        type: 'joined',
        roomCode: code,
        playerId: client.id,
      });
      this.broadcastAll(room);
      this.refreshEmptyOnlineWatch(room);
      return;
    }

    const seat = this.nextFreeSeat(room);
    if (seat < 0) {
      room.spectators.set(client.id, { name: trimmed, avatarId: av });
      client.name = trimmed;
      client.avatarId = av;
      client.roomCode = code;
      client.spectating = true;
      this.send(client, {
        type: 'joined',
        roomCode: code,
        playerId: client.id,
      });
      this.broadcastAll(room);
      this.refreshEmptyOnlineWatch(room);
      return;
    }

    const token = uuidv4();
    const player: SeatPlayer = {
      seat,
      id: client.id,
      name: trimmed,
      avatarId: av,
      avatarUrl: client.pendingAvatarUrl,
      reconnectToken: token,
      isBot: false,
      chips: room.settings.startingChips,
      bet: 0,
      totalBet: 0,
      folded: false,
      allIn: false,
      holeCards: [],
      connected: true,
      lastAction: null,
    };
    room.engine.seats.push(player);
    room.engine.seats.sort((a, b) => a.seat - b.seat);
    room.seatByPlayer.set(client.id, seat);
    room.tokenBySeat.set(seat, token);
    this.recordBuyIn(room, trimmed, av, room.settings.startingChips, false);
    client.name = trimmed;
    client.avatarId = av;
    client.roomCode = code;
    client.spectating = false;
    if (!room.engine.seats.some((s) => !s.isBot && s.id === room.hostId)) {
      room.hostId = client.id;
    }

    this.send(client, {
      type: 'joined',
      roomCode: code,
      playerId: client.id,
    });
    this.broadcastAll(room);
    this.refreshEmptyOnlineWatch(room);
  }

  /** 观战者入座 */
  private sitDown(client: ClientConn): void {
    if (!client.roomCode || !client.spectating) {
      this.send(client, { type: 'error', message: '你当前不是观战状态' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    if (room.sessionEnded) {
      this.send(client, {
        type: 'error',
        message: '会话表决中，请等结束后再入座',
      });
      return;
    }
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      this.send(client, {
        type: 'error',
        message: '牌局进行中，请等本局结束后再入座',
      });
      return;
    }
    if (room.engine.seats.length >= MAX_SEATS) {
      this.send(client, { type: 'error', message: '座位已满' });
      return;
    }
    const seat = this.nextFreeSeat(room);
    if (seat < 0) {
      this.send(client, { type: 'error', message: '座位已满' });
      return;
    }
    const sp = room.spectators.get(client.id);
    const name = sp?.name || client.name;
    const av = sp?.avatarId ?? client.avatarId;
    if (room.engine.seats.some((s) => s.name === name)) {
      this.send(client, { type: 'error', message: '该昵称已在座位上' });
      return;
    }

    room.spectators.delete(client.id);
    const token = uuidv4();
    const player: SeatPlayer = {
      seat,
      id: client.id,
      name,
      avatarId: av,
      avatarUrl: client.pendingAvatarUrl,
      reconnectToken: token,
      isBot: false,
      chips: room.settings.startingChips,
      bet: 0,
      totalBet: 0,
      folded: false,
      allIn: false,
      holeCards: [],
      connected: true,
      lastAction: null,
    };
    room.engine.seats.push(player);
    room.engine.seats.sort((a, b) => a.seat - b.seat);
    room.seatByPlayer.set(client.id, seat);
    room.tokenBySeat.set(seat, token);
    this.recordBuyIn(room, name, av, room.settings.startingChips, false);
    client.spectating = false;
    client.name = name;
    client.avatarId = av;
    // 无在座真人房主时（如仅剩机器人+观战），入座者接管房主
    if (!room.engine.seats.some((s) => !s.isBot && s.id === room.hostId)) {
      room.hostId = client.id;
    }
    this.broadcastAll(room);
    this.refreshEmptyOnlineWatch(room);
  }

  private reconnect(
    client: ClientConn,
    roomCode: string,
    name: string,
    avatarId: number | undefined,
    force: boolean
  ): void {
    const code = (roomCode || '').trim().toUpperCase();
    const trimmed = (name || '').trim().slice(0, 12);
    if (!trimmed) {
      this.send(client, { type: 'error', message: '请输入昵称' });
      return;
    }
    const room = this.rooms.get(code);
    if (!room) {
      this.send(client, { type: 'error', message: '房间不存在或已解散' });
      return;
    }
    const player = room.engine.seats.find(
      (s) => !s.isBot && s.name === trimmed
    );
    if (!player) {
      this.send(client, {
        type: 'error',
        message: '未找到该昵称座位，请确认房间号与昵称一致',
      });
      return;
    }
    // 主动离席幽灵：禁止「重连回座」，改为观战进房
    if (room.leftMidHand.has(player.seat)) {
      this.joinRoom(client, code, trimmed, avatarId, true);
      return;
    }
    const seat = player.seat;

    // 是否已有在线连接占用该座位
    let onlineClient: ClientConn | null = null;
    for (const [, c] of this.clients) {
      if (
        c !== client &&
        c.roomCode === code &&
        room.seatByPlayer.get(c.id) === seat &&
        c.ws.readyState === WebSocket.OPEN
      ) {
        onlineClient = c;
        break;
      }
    }

    if (onlineClient && player.connected && !force) {
      this.send(client, {
        type: 'reconnect_conflict',
        roomCode: code,
        name: trimmed,
        message: `「${trimmed}」已在线，是否顶号进入？`,
      });
      return;
    }

    if (onlineClient) {
      onlineClient.roomCode = null;
      this.send(onlineClient, {
        type: 'kicked',
        message: '你的账号已在其他设备登录（被顶号）',
      });
      try {
        onlineClient.ws.close();
      } catch {
        /* ignore */
      }
    }

    if (client.roomCode && client.roomCode !== code) this.leaveRoom(client, true);

    const oldId = player.id;
    room.seatByPlayer.delete(oldId);
    player.id = client.id;
    player.connected = true;
    if (avatarId !== undefined) player.avatarId = normalizeAvatar(avatarId);
    if (client.pendingAvatarUrl) player.avatarUrl = client.pendingAvatarUrl;
    room.seatByPlayer.set(client.id, seat);

    const dt = room.disconnectTimers.get(seat);
    if (dt) {
      clearTimeout(dt);
      room.disconnectTimers.delete(seat);
    }

    if (room.hostId === oldId) room.hostId = client.id;

    room.spectators.delete(client.id);
    client.name = player.name;
    client.avatarId = player.avatarId;
    client.roomCode = code;
    client.spectating = false;

    this.send(client, {
      type: 'reconnected',
      roomCode: code,
      playerId: client.id,
    });
    this.broadcastAll(room);
    this.refreshEmptyOnlineWatch(room);
  }

  /** soft=false means disconnect (keep seat); soft=true means voluntary leave */
  private leaveRoom(client: ClientConn, voluntary: boolean): void {
    const code = client.roomCode;
    if (!code) return;
    const room = this.rooms.get(code);
    if (client.micOn && room) {
      const seat = room.seatByPlayer.get(client.id);
      const p = seat !== undefined
        ? room.engine.seats.find((s) => s.seat === seat)
        : undefined;
      client.micOn = false;
      if (p) {
        const msg: ServerMessage = {
          type: 'mic', seat: p.seat, name: p.name, on: false,
        };
        for (const c of this.clients.values()) {
          if (c.roomCode === code && c.id !== client.id) this.send(c, msg);
        }
      }
    } else {
      client.micOn = false;
    }
    client.roomCode = null;
    const wasSpectating = client.spectating;
    client.spectating = false;
    if (!room) return;

    // 观战离开：不碰座位与生涯战绩
    if (wasSpectating || room.spectators.has(client.id)) {
      room.spectators.delete(client.id);
      this.broadcastAll(room);
      this.refreshEmptyOnlineWatch(room);
      return;
    }

    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;

    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p) return;

    if (voluntary) {
      const midHand =
        room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over';
      if (midHand) {
        this.voluntaryLeaveMidHand(room, seat, p);
      } else {
        this.removeSeat(room, seat);
      }
      return;
    }

    // Disconnect: keep seat for reconnect
    p.connected = false;
    // 表决中断线且未投票 → 立即默认「继续」，避免卡死
    if (room.sessionEnded && !room.sessionVotes.has(seat)) {
      room.sessionVotes.set(seat, 'continue');
      this.resolveSessionVotes(room);
    } else {
      // 意外断线只更新在线状态，仍由原定时器到期后过牌或弃牌。
      this.broadcastAll(room);
    }

    // Grace period then remove if still disconnected and waiting
    const existing = room.disconnectTimers.get(seat);
    if (existing) clearTimeout(existing);
    const timer = setTimeout(() => {
      room.disconnectTimers.delete(seat);
      const still = room.engine.seats.find((s) => s.seat === seat);
      if (still && !still.connected && !still.isBot) {
        if (room.engine.phase === 'waiting' || room.engine.phase === 'hand_over') {
          this.removeSeat(room, seat);
        }
      }
    }, RECONNECT_GRACE_MS);
    room.disconnectTimers.set(seat, timer);
    this.refreshEmptyOnlineWatch(room);
  }

  /**
   * 局中主动离席：弃牌并 afterAction；兑现剩余筹码；幽灵席不触发「玩破产」会话结束。
   */
  private voluntaryLeaveMidHand(
    room: Room,
    seat: number,
    p: SeatPlayer,
  ): void {
    const { currentSeat, phase } = room.engine;
    room.engine.foldOnLeave(seat);

    // 先兑现再清零，标记为离席而非玩破产
    this.recordCashOut(room, p.name, p.chips);
    room.leftMidHand.add(seat);
    p.chips = 0;
    p.connected = false;
    if (!p.allIn) p.folded = true;

    room.seatByPlayer.delete(p.id);
    room.tokenBySeat.delete(seat);
    const dt = room.disconnectTimers.get(seat);
    if (dt) clearTimeout(dt);
    room.disconnectTimers.delete(seat);
    room.readySeats.delete(seat);
    this.transferHostIfNeeded(room, p.id);

    // 同轮仍由原玩家行动时保留原定时器，不能因他人离席延长倒计时。
    if (room.engine.phase !== phase || room.engine.currentSeat !== currentSeat) {
      this.afterAction(room);
    } else {
      this.broadcastAll(room);
    }

    // 若本手已结束（或 afterAction 刚结束），立刻清幽灵席
    this.purgeLeftMidHandSeats(room);

    if (
      room.engine.seats.filter((s) => !s.isBot).length === 0 &&
      room.spectators.size === 0
    ) {
      this.destroyRoom(room);
      return;
    }
    this.refreshEmptyOnlineWatch(room);
  }

  private transferHostIfNeeded(room: Room, leavingId: string): void {
    if (room.hostId !== leavingId) return;
    const nextOnline = room.engine.seats.find(
      (s) => !s.isBot && s.connected && s.id !== leavingId,
    );
    const nextAny = room.engine.seats.find(
      (s) => !s.isBot && s.id !== leavingId,
    );
    if (nextOnline) {
      room.hostId = nextOnline.id;
      return;
    }
    if (nextAny) {
      room.hostId = nextAny.id;
      return;
    }
    // 无在座真人：暂授第一位观战者；其 sit_down 时若仍无真人房主则正式接管
    const firstSpec = room.spectators.keys().next().value as string | undefined;
    if (firstSpec) room.hostId = firstSpec;
  }

  /** 本手结束后移除局中离席幽灵；兑现离席后可能赢回的筹码（如全下摊牌） */
  private purgeLeftMidHandSeats(room: Room): void {
    if (room.leftMidHand.size === 0) return;
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      return;
    }
    for (const seat of [...room.leftMidHand]) {
      room.leftMidHand.delete(seat);
      const p = room.engine.seats.find((s) => s.seat === seat);
      if (!p) continue;
      // 弃牌离席时筹码已兑现为 0；全下离席可能在摊牌后有赢码
      if (p.chips > 0) this.recordCashOut(room, p.name, p.chips);
      room.engine.seats = room.engine.seats.filter((s) => s.seat !== seat);
      room.readySeats.delete(seat);
      room.sessionVotes.delete(seat);
      room.seatByPlayer.delete(p.id);
      room.tokenBySeat.delete(seat);
      this.transferHostIfNeeded(room, p.id);
    }
  }

  private removeSeat(room: Room, seat: number): void {
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p) return;

    // 局中离席走专用路径（fold + afterAction + 兑现）
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      this.voluntaryLeaveMidHand(room, seat, p);
      return;
    }

    const alreadyCashed = room.leftMidHand.has(seat);
    room.leftMidHand.delete(seat);

    room.seatByPlayer.delete(p.id);
    room.tokenBySeat.delete(seat);
    const dt = room.disconnectTimers.get(seat);
    if (dt) clearTimeout(dt);
    room.disconnectTimers.delete(seat);

    // 离席兑现筹码，战绩保留在 lifetime（局中离席已兑现则跳过）
    if (!alreadyCashed) this.recordCashOut(room, p.name, p.chips);
    room.engine.seats = room.engine.seats.filter((s) => s.seat !== seat);
    room.readySeats.delete(seat);

    this.transferHostIfNeeded(room, p.id);

    // 无人入座且无观战 → 销毁；仅观战仍保留房间
    if (
      room.engine.seats.filter((s) => !s.isBot).length === 0 &&
      room.spectators.size === 0
    ) {
      this.destroyRoom(room);
      return;
    }

    // 表决中有人离席：去掉其票并重新统计
    if (room.sessionEnded) {
      room.sessionVotes.delete(seat);
      if (!room.sessionEndedBy || room.sessionEndedBy === p.name) {
        room.sessionEndedBy = this.firstBrokeHumanName(room);
      }
      this.resolveSessionVotes(room);
      this.refreshEmptyOnlineWatch(room);
      return;
    }

    // 超时释放座位也会转移房主，留桌玩家需要立即看到新的权限。
    this.broadcastAll(room);
    this.refreshEmptyOnlineWatch(room);
  }

  private onDisconnect(client: ClientConn): void {
    this.leaveRoom(client, false);
  }

  private destroyRoom(room: Room): void {
    this.clearTimers(room);
    for (const t of room.disconnectTimers.values()) clearTimeout(t);
    room.disconnectTimers.clear();
    room.readySeats.clear();
    for (const [, client] of this.clients) {
      if (client.roomCode === room.code) client.roomCode = null;
    }
    this.rooms.delete(room.code);
  }

  private clearTimers(room: Room): void {
    for (const t of room.botTimers) clearTimeout(t);
    room.botTimers = [];
    if (room.nextHandTimer) clearTimeout(room.nextHandTimer);
    room.nextHandTimer = null;
    this.clearActionClock(room);
    if (room.autoReadyTimer) clearTimeout(room.autoReadyTimer);
    room.autoReadyTimer = null;
    if (room.sessionVoteTimer) clearTimeout(room.sessionVoteTimer);
    room.sessionVoteTimer = null;
    if (room.emptyOnlineTimer) clearTimeout(room.emptyOnlineTimer);
    room.emptyOnlineTimer = null;
  }

  private pickBotName(usedNames: Set<string>, preferred?: string): string {
    const raw = (preferred || '').trim().slice(0, 20);
    // 兼容旧客户端带（AI）后缀
    const want = raw.replace(/（AI）$/u, '').trim();
    if (want && !usedNames.has(want)) {
      if (
        (BOT_NAMES as string[]).includes(want) ||
        /^[\u4e00-\u9fa5A-Za-z0-9_]{2,12}$/.test(want)
      ) {
        return want;
      }
    }
    const free = BOT_NAMES.filter((n) => !usedNames.has(n));
    if (free.length) return free[Math.floor(Math.random() * free.length)];
    for (let i = 2; i < 20; i++) {
      const n = `神秘人${i}`;
      if (!usedNames.has(n)) return n;
    }
    return '神秘人';
  }

  private addBot(client: ClientConn, preferredName?: string): void {
    const room = this.getHostRoom(client);
    if (!room) return;
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      this.send(client, { type: 'error', message: '牌局中不能添加机器人' });
      return;
    }
    if (room.engine.seats.length >= MAX_SEATS) {
      this.send(client, { type: 'error', message: '座位已满' });
      return;
    }
    const seat = this.nextFreeSeat(room);
    const usedNames = new Set(room.engine.seats.map((s) => s.name));
    const name = this.pickBotName(usedNames, preferredName);
    const bot: SeatPlayer = {
      seat,
      id: `bot-${uuidv4()}`,
      name,
      avatarId: Math.floor(Math.random() * AVATAR_COUNT),
      avatarUrl: null,
      reconnectToken: uuidv4(),
      isBot: true,
      chips: room.settings.startingChips,
      bet: 0,
      totalBet: 0,
      folded: false,
      allIn: false,
      holeCards: [],
      connected: true,
      lastAction: null,
    };
    room.engine.seats.push(bot);
    room.engine.seats.sort((a, b) => a.seat - b.seat);
    room.seatByPlayer.set(bot.id, seat);
    room.tokenBySeat.set(seat, bot.reconnectToken);
    this.recordBuyIn(room, name, bot.avatarId, room.settings.startingChips, true);
    this.broadcastAll(room);
  }

  private removeBot(client: ClientConn, seat: number): void {
    const room = this.getHostRoom(client);
    if (!room) return;
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      this.send(client, { type: 'error', message: '牌局中不能移除机器人' });
      return;
    }
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p?.isBot) {
      this.send(client, { type: 'error', message: '该座位不是机器人' });
      return;
    }
    this.recordCashOut(room, p.name, p.chips);
    room.engine.seats = room.engine.seats.filter((s) => s.seat !== seat);
    room.seatByPlayer.delete(p.id);
    room.tokenBySeat.delete(seat);
    room.readySeats.delete(seat);
    this.broadcastAll(room);
  }

  private startGame(client: ClientConn): void {
    const room = this.getHostRoom(client);
    if (!room) return;
    if (room.sessionEnded) {
      this.send(client, {
        type: 'error',
        message: '本局已结束：请在排行榜中统一选择「准备继续」或「开新一局」',
      });
      return;
    }
    // 首局由房主开始；局间必须全员准备，不能直接点开始跳过
    if (room.engine.phase === 'hand_over' && room.engine.handNumber > 0) {
      this.send(client, {
        type: 'error',
        message: '请等待所有人点「准备」后再开下一局（方便核对牌面）',
      });
      return;
    }
    if (room.engine.phase !== 'waiting') {
      this.send(client, { type: 'error', message: '牌局已在进行中' });
      return;
    }
    const alive = room.engine.seats.filter((p) => p.chips > 0);
    if (alive.length < 2) {
      this.send(client, {
        type: 'error',
        message: '至少需要2名有筹码的玩家（可添加机器人）',
      });
      return;
    }
    this.beginHand(room);
  }

  /** 局间（含表决/等待/手间），非牌局进行中 */
  private isBetweenHands(room: Room): boolean {
    return (
      room.sessionEnded ||
      room.engine.phase === 'waiting' ||
      room.engine.phase === 'hand_over'
    );
  }

  /** 入座真人破产且补筹次数已满（局中离席幽灵不计） */
  private hasHumanBrokeAtMaxRebuy(room: Room): boolean {
    return room.engine.seats.some(
      (p) =>
        !p.isBot &&
        p.chips <= 0 &&
        !room.leftMidHand.has(p.seat) &&
        (room.rebuyCountByName.get(p.name) || 0) >= MAX_REBUYS_PER_SESSION,
    );
  }

  private notifyRoom(room: Room, message: string): void {
    for (const [, client] of this.clients) {
      if (client.roomCode !== room.code) continue;
      this.send(client, { type: 'error', message });
    }
  }

  /**
   * 局间若有人破产且补筹已满 → 与全员「开新一局」相同重置，避免无法准备/开下一手。
   * 牌局进行中绝不强制。
   * @returns 是否已强制重置
   */
  private maybeForceNewGameForMaxRebuy(room: Room): boolean {
    if (!this.isBetweenHands(room)) return false;
    if (!this.hasHumanBrokeAtMaxRebuy(room)) return false;
    this.clearSessionEndState(room);
    this.resetSessionStacks(room);
    this.broadcastAll(room);
    this.notifyRoom(room, '补筹次数已满，已强制开新一局');
    return true;
  }

  /**
   * 重置会话筹码与补筹次数（房间生涯榜保留）。
   * 每人先兑现当前筹码，再按起始筹码记一笔新买入。
   */
  private resetSessionStacks(room: Room): void {
    this.clearTimers(room);
    for (const p of room.engine.seats) {
      this.recordCashOut(room, p.name, p.chips);
      p.chips = room.settings.startingChips;
      p.bet = 0;
      p.totalBet = 0;
      p.folded = false;
      p.allIn = false;
      p.holeCards = [];
      p.lastAction = null;
      this.recordBuyIn(
        room,
        p.name,
        p.avatarId,
        room.settings.startingChips,
        p.isBot,
      );
    }
    room.rebuyCountByName.clear();
    room.readySeats.clear();
    room.engine.phase = 'waiting';
    room.engine.handNumber = 0;
    room.engine.communityCards = [];
    room.engine.currentSeat = null;
    room.engine.dealerSeat = null;
    room.engine.lastResult = null;
  }

  private clearSessionEndState(room: Room): void {
    room.sessionEnded = false;
    room.sessionEndedBy = null;
    room.sessionVotes.clear();
    room.sessionVoteMismatch = false;
    if (room.sessionVoteTimer) {
      clearTimeout(room.sessionVoteTimer);
      room.sessionVoteTimer = null;
    }
  }

  private seatedHumans(room: Room) {
    return room.engine.seats.filter((p) => !p.isBot);
  }

  /** 真人破产 → 进入表决，不自动开下一手 */
  private enterSessionEndVote(room: Room): void {
    room.sessionEnded = true;
    room.sessionEndedBy = this.firstBrokeHumanName(room);
    room.sessionVotes.clear();
    room.sessionVoteMismatch = false;
    room.readySeats.clear();
    if (room.autoReadyTimer) {
      clearTimeout(room.autoReadyTimer);
      room.autoReadyTimer = null;
    }
    if (room.sessionVoteTimer) {
      clearTimeout(room.sessionVoteTimer);
      room.sessionVoteTimer = null;
    }
    this.broadcastAll(room);

    // 45 秒后所有未投票真人默认「准备继续」（含在线挂机），避免表决卡死
    room.sessionVoteTimer = setTimeout(() => {
      room.sessionVoteTimer = null;
      if (!room.sessionEnded) return;
      let changed = false;
      for (const p of this.seatedHumans(room)) {
        if (!room.sessionVotes.has(p.seat)) {
          room.sessionVotes.set(p.seat, 'continue');
          changed = true;
        }
      }
      if (changed) this.resolveSessionVotes(room);
      else this.broadcastAll(room);
    }, 45000);
  }

  private sessionChoice(client: ClientConn, choice: SessionEndChoice): void {
    if (choice !== 'continue' && choice !== 'new_game') {
      this.send(client, { type: 'error', message: '无效选择' });
      return;
    }
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    if (!room.sessionEnded) {
      this.send(client, { type: 'error', message: '当前不是结算表决阶段' });
      return;
    }
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) {
      this.send(client, { type: 'error', message: '你不在座位上' });
      return;
    }
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.isBot) {
      this.send(client, { type: 'error', message: '仅入座真人可表决' });
      return;
    }
    room.sessionVotes.set(seat, choice);
    this.resolveSessionVotes(room);
  }

  /**
   * 全员一致才生效；不一致则保持排行榜并允许改选。
   */
  private resolveSessionVotes(room: Room): void {
    if (!room.sessionEnded) return;
    const humans = this.seatedHumans(room);
    if (humans.length === 0) {
      this.clearSessionEndState(room);
      room.engine.phase = 'waiting';
      this.broadcastAll(room);
      return;
    }
    const allVoted = humans.every((p) => room.sessionVotes.has(p.seat));
    if (!allVoted) {
      room.sessionVoteMismatch = false;
      this.broadcastAll(room);
      return;
    }
    const choices = new Set(humans.map((p) => room.sessionVotes.get(p.seat)!));
    if (choices.size > 1) {
      room.sessionVoteMismatch = true;
      this.broadcastAll(room);
      return;
    }
    const decision = [...choices][0];
    room.sessionVoteMismatch = false;
    if (decision === 'new_game') {
      this.clearSessionEndState(room);
      this.resetSessionStacks(room);
      this.broadcastAll(room);
      return;
    }
    // 全员「准备继续」：保留筹码/买入/补筹次数，进入局间准备
    this.clearSessionEndState(room);
    this.enterReadyPhase(room);
  }

  private playerReady(client: ClientConn): void {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    if (room.sessionEnded) {
      this.send(client, {
        type: 'error',
        message: '请先在排行榜中选择「准备继续」或「开新一局」',
      });
      return;
    }
    if (room.engine.phase !== 'hand_over' || room.engine.handNumber <= 0) {
      this.send(client, { type: 'error', message: '当前不是准备阶段' });
      return;
    }
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) {
      this.send(client, { type: 'error', message: '你不在座位上' });
      return;
    }
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.chips <= 0) {
      if (this.maybeForceNewGameForMaxRebuy(room)) return;
      this.send(client, {
        type: 'error',
        message: '请先补筹后再点「准备」',
      });
      return;
    }
    room.readySeats.add(seat);
    this.broadcastAll(room);
    this.tryStartAfterReady(room);
  }

  /** 入座真人筹码是否已归零（AI 不算；局中主动离席幽灵不算「玩破产」） */
  private hasBrokeHuman(room: Room): boolean {
    return room.engine.seats.some(
      (p) => !p.isBot && p.chips <= 0 && !room.leftMidHand.has(p.seat),
    );
  }

  private firstBrokeHumanName(room: Room): string | null {
    const p = room.engine.seats.find(
      (s) => !s.isBot && s.chips <= 0 && !room.leftMidHand.has(s.seat),
    );
    return p?.name ?? null;
  }

  private enterReadyPhase(room: Room): void {
    // 「准备继续」后若有人破产且补筹已满，直接开新一局，避免卡死
    if (this.maybeForceNewGameForMaxRebuy(room)) return;

    room.readySeats.clear();
    if (room.autoReadyTimer) clearTimeout(room.autoReadyTimer);
    room.autoReadyTimer = null;

    // 机器人自动准备；断线玩家稍后自动准备，避免卡死
    for (const p of room.engine.seats) {
      if (p.chips <= 0) continue;
      if (p.isBot) room.readySeats.add(p.seat);
    }
    this.broadcastAll(room);

    if (this.allRequiredReady(room)) {
      this.tryStartAfterReady(room);
      return;
    }

    // 45 秒后给仍断线的有筹码玩家自动点准备
    room.autoReadyTimer = setTimeout(() => {
      room.autoReadyTimer = null;
      if (room.engine.phase !== 'hand_over' || room.sessionEnded) return;
      for (const p of room.engine.seats) {
        if (p.chips > 0 && !p.connected && !p.isBot) {
          room.readySeats.add(p.seat);
        }
      }
      this.broadcastAll(room);
      this.tryStartAfterReady(room);
    }, 45000);
  }

  private allRequiredReady(room: Room): boolean {
    const required = room.engine.seats.filter((p) => p.chips > 0);
    if (required.length < 2) return false;
    return required.every((p) => room.readySeats.has(p.seat));
  }

  private tryStartAfterReady(room: Room): void {
    if (room.engine.phase !== 'hand_over') return;
    if (room.sessionEnded) return;
    // 仍有破产真人：若已无法补筹则强制开新一局，否则等补筹或离席
    if (this.hasBrokeHuman(room)) {
      this.maybeForceNewGameForMaxRebuy(room);
      return;
    }
    if (!this.allRequiredReady(room)) return;
    // 仍至少 2 人有筹码
    const alive = room.engine.seats.filter((p) => p.chips > 0);
    if (alive.length < 2) {
      room.engine.phase = 'waiting';
      room.engine.currentSeat = null;
      room.readySeats.clear();
      this.broadcastAll(room);
      return;
    }
    this.beginHand(room);
  }

  private beginHand(room: Room): void {
    this.clearTimers(room);
    room.readySeats.clear();
    this.clearSessionEndState(room);
    room.engine.seats = room.engine.seats.filter((p) => p.chips > 0 || !p.isBot);
    room.engine.lastResult = null;
    const level = settingsAt(room, room.engine.handNumber + 1);
    room.engine.smallBlind = level.smallBlind;
    room.engine.bigBlind = level.bigBlind;
    room.engine.maxRaiseSize = room.settings.maxRaise;
    room.engine.allowPreflopRaise = room.settings.allowPreflopRaise;
    room.engine.startHand();
    this.afterAction(room);
  }

  private playerAction(
    client: ClientConn,
    action: 'fold' | 'check' | 'call' | 'raise' | 'all_in',
    amount?: number
  ): void {
    const room = client.roomCode ? this.rooms.get(client.roomCode) : undefined;
    if (!room) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) {
      this.send(client, { type: 'error', message: '你不在座位上' });
      return;
    }
    const result = room.engine.applyAction(seat, action, amount);
    if (!result.ok) {
      this.send(client, { type: 'error', message: result.error });
      return;
    }
    this.afterAction(room);
  }

  private setAvatar(client: ClientConn, avatarId: number): void {
    const av = normalizeAvatar(avatarId);
    client.avatarId = av;
    if (!client.roomCode) return;
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (p) {
      p.avatarId = av;
      p.avatarUrl = null;
    }
    this.broadcastAll(room);
  }

  private uploadAvatar(client: ClientConn, data: string, mime?: string): void {
    if (!data || typeof data !== 'string') {
      this.send(client, { type: 'error', message: '头像数据无效' });
      return;
    }
    const saved = saveAvatarBase64(client.id, data, mime || 'image/jpeg');
    if (!saved.ok) {
      this.send(client, { type: 'error', message: saved.error });
      return;
    }
    client.pendingAvatarUrl = saved.url;
    if (!client.roomCode) {
      // 大厅预上传，进房时自动带上
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p) return;
    p.avatarUrl = saved.url;
    this.broadcastAll(room);
  }

  private setMic(client: ClientConn, on: boolean): void {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.isBot) return;
    client.micOn = on;
    const msg: ServerMessage = {
      type: 'mic',
      seat: p.seat,
      name: p.name,
      on,
    };
    for (const c of this.clients.values()) {
      if (c.roomCode === room.code) this.send(c, msg);
    }
  }

  private relayVoiceChunk(
    client: ClientConn,
    data: string,
    mime?: string,
  ): void {
    if (!client.micOn || !client.roomCode) return;
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.isBot) return;
    const b64 = (data || '').replace(/^data:[^;]+;base64,/, '');
    if (!b64 || b64.length > MAX_VOICE_B64) return;
    const safeMime =
      typeof mime === 'string' && mime.length < 64
        ? mime
        : 'audio/webm';
    const msg: ServerMessage = {
      type: 'voice_chunk',
      seat: p.seat,
      name: p.name,
      data: b64,
      mime: safeMime,
      ts: Date.now(),
    };
    for (const c of this.clients.values()) {
      if (c.roomCode === room.code && c.id !== client.id) this.send(c, msg);
    }
  }

  private chat(
    client: ClientConn,
    text: string,
    voice?: {
      key?: string;
      name?: string;
      locale?: string;
      id?: string;
      gender?: 'female' | 'male' | 'unknown';
    },
  ): void {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) return;
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p) return;
    const cleaned = (text || '').trim().slice(0, MAX_CHAT_LEN);
    if (!cleaned) return;

    const message: ChatMessage = {
      id: uuidv4(),
      seat: p.seat,
      name: p.name,
      avatarId: p.avatarId,
      text: cleaned,
      ts: Date.now(),
      voice: voice
        ? {
            key: voice.key?.slice(0, 32),
            name: voice.name?.slice(0, 80),
            locale: voice.locale?.slice(0, 32),
            id: voice.id?.slice(0, 120),
            gender:
              voice.gender === 'female' || voice.gender === 'male'
                ? voice.gender
                : voice.gender === 'unknown'
                  ? 'unknown'
                  : undefined,
          }
        : undefined,
    };
    room.chat.push(message);
    if (room.chat.length > MAX_CHAT) room.chat.splice(0, room.chat.length - MAX_CHAT);

    for (const [, c] of this.clients) {
      if (c.roomCode === room.code) this.send(c, { type: 'chat', message });
    }
  }

  private throwProp(client: ClientConn, toSeat: number, prop: PropType): void {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
    const fromSeat = room.seatByPlayer.get(client.id);
    if (fromSeat === undefined) return;
    if (!PROP_TYPES.includes(prop)) {
      this.send(client, { type: 'error', message: '未知道具' });
      return;
    }
    const from = room.engine.seats.find((s) => s.seat === fromSeat);
    const to = room.engine.seats.find((s) => s.seat === toSeat);
    if (!from || !to) {
      this.send(client, { type: 'error', message: '目标座位无效' });
      return;
    }
    if (fromSeat === toSeat) {
      this.send(client, { type: 'error', message: '不能丢给自己' });
      return;
    }

    const payload = {
      type: 'prop' as const,
      fromSeat,
      toSeat,
      prop,
      fromName: from.name,
      toName: to.name,
      ts: Date.now(),
    };
    for (const [, c] of this.clients) {
      if (c.roomCode === room.code) this.send(c, payload);
    }
  }

  private afterAction(room: Room): void {
    // 开局和每次行动后都先确定新行动位的时限，再统一发送状态。
    this.scheduleHumanTimeout(room);
    this.broadcastAll(room);
    if (room.engine.phase === 'hand_over' && room.engine.lastResult) {
      this.clearBotTimers(room);
      this.emitHandResult(room);
      // 先清局中离席幽灵，再判断是否有人玩破产
      this.purgeLeftMidHandSeats(room);
      const hands = room.settings.roundHands;
      if (this.hasBrokeHuman(room) || (hands && room.engine.handNumber % hands === 0)) {
        this.enterSessionEndVote(room);
      } else {
        this.enterReadyPhase(room);
      }
      return;
    }
    this.scheduleBots(room);
  }

  private emitHandResult(room: Room): void {
    const result = room.engine.lastResult;
    if (!result) return;
    // An uncontested hand never exposes the winner's cards to opponents or spectators.
    const publicResult = { ...result, roomCode: room.code, winners: result.winners.map(w =>
      w.handRank === '对手弃牌' ? { ...w, holeCards: [] } : w) };
    for (const [, client] of this.clients) {
      if (client.roomCode !== room.code) continue;
      this.send(client, { type: 'hand_result', result: publicResult });
    }
  }


  private clearBotTimers(room: Room): void {
    for (const t of room.botTimers) clearTimeout(t);
    room.botTimers = [];
  }

  private scheduleBots(room: Room): void {
    this.clearBotTimers(room);
    const seat = room.engine.currentSeat;
    if (seat === null) return;
    const player = room.engine.seats.find((p) => p.seat === seat);
    if (!player?.isBot) return;
    const legal = room.engine.getLegalActions(seat);
    if (!legal) return;

    const decision = decideBotAction(
      player,
      room.engine.communityCards,
      legal,
      room.engine.snapshot().pot,
      room.engine.bigBlind
    );

    const timer = setTimeout(() => {
      if (room.engine.currentSeat !== seat) return;
      const r = room.engine.applyAction(seat, decision.action, decision.amount);
      if (!r.ok) {
        const legal2 = room.engine.getLegalActions(seat);
        if (!legal2) return;
        if (legal2.check) room.engine.applyAction(seat, 'check');
        else if (legal2.call) room.engine.applyAction(seat, 'call');
        else room.engine.applyAction(seat, 'fold');
      }
      this.afterAction(room);
    }, decision.delayMs);
    room.botTimers.push(timer);
  }

  private clearActionClock(room: Room): void {
    if (room.actionClock) clearTimeout(room.actionClock.timer);
    room.actionClock = null;
  }

  private scheduleHumanTimeout(room: Room): void {
    this.clearActionClock(room);
    const seat = room.engine.currentSeat;
    if (seat === null) return;
    const player = room.engine.seats.find((p) => p.seat === seat);
    if (!player || player.isBot) return;

    const ms = player.connected ? ACTION_TIMEOUT_MS : ACTION_TIMEOUT_DISC_MS;
    const deadline = Date.now() + ms;
    const timer = setTimeout(() => {
      if (room.actionClock?.timer !== timer || room.engine.currentSeat !== seat) return;
      room.actionClock = null;
      const legal = room.engine.getLegalActions(seat);
      if (!legal) {
        // 状态异常：清截止时间并重广播，避免永远卡在某人行动位
        this.broadcastAll(room);
        return;
      }
      const r = legal.check
        ? room.engine.applyAction(seat, 'check', undefined, 'timeout')
        : room.engine.applyAction(seat, 'fold', undefined, 'timeout');
      if (r.ok) this.afterAction(room);
      else this.broadcastAll(room);
    }, ms);
    room.actionClock = { timer, deadline, durationMs: ms };
  }

  private getHostRoom(client: ClientConn): Room | null {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return null;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) {
      this.send(client, { type: 'error', message: '房间不存在' });
      return null;
    }
    if (room.hostId !== client.id) {
      this.send(client, { type: 'error', message: '只有房主可以操作' });
      return null;
    }
    return room;
  }

  private nextFreeSeat(room: Room): number {
    const used = new Set(room.engine.seats.map((s) => s.seat));
    for (let i = 0; i < MAX_SEATS; i++) {
      if (!used.has(i)) return i;
    }
    return -1;
  }

  private buildState(room: Room, viewerId: string): RoomStatePayload {
    const engine = room.engine;
    const viewerSeat = room.seatByPlayer.get(viewerId) ?? null;
    const showAll = engine.phase === 'showdown' || (engine.phase === 'hand_over' &&
      !!engine.lastResult && !engine.lastResult.winners.some(w => w.handRank === '对手弃牌'));
    const settings = settingsAt(room);
    const blinds = this.inferBlindSeats(engine);

    const micOnByPlayer = new Map<string, boolean>();
    for (const c of this.clients.values()) {
      if (c.roomCode === room.code && c.micOn) {
        micOnByPlayer.set(c.id, true);
      }
    }

    const seats: PublicSeat[] = [];
    const micOnSeats: number[] = [];
    for (let i = 0; i < MAX_SEATS; i++) {
      const p = engine.seats.find((s) => s.seat === i);
      if (!p) continue;
      const isViewer = p.id === viewerId;
      const reveal =
        isViewer ||
        (showAll && !p.folded && p.holeCards.length > 0);
      const micOn = !p.isBot && !!micOnByPlayer.get(p.id);
      if (micOn) micOnSeats.push(p.seat);

      seats.push({
        seat: p.seat,
        id: p.id,
        name: p.name,
        avatarId: p.avatarId,
        avatarUrl: p.avatarUrl,
        isBot: p.isBot,
        chips: p.chips,
        bet: p.bet,
        folded: p.folded,
        allIn: p.allIn,
        connected: p.connected,
        micOn,
        isDealer: engine.dealerSeat === p.seat,
        isSmallBlind: blinds.sb === p.seat,
        isBigBlind: blinds.bb === p.seat,
        holeCards: reveal ? p.holeCards : undefined,
        lastAction: p.lastAction,
      });
    }

    // 生涯榜：离开房间不清除；按净分排序
    const seatedByName = new Map(engine.seats.map((p) => [p.name, p]));
    const ranking: RankingEntry[] = [...room.lifetime.values()]
      .map((rec) => {
        const seated = seatedByName.get(rec.name);
        const chips = seated ? seated.chips : 0;
        const net = rec.cashOut + chips - rec.totalBuyIn;
        const spectating = [...room.spectators.values()].some(
          (s) => s.name === rec.name,
        );
        return {
          seat: seated ? seated.seat : -1,
          name: rec.name,
          avatarId: seated?.avatarId ?? rec.avatarId,
          chips,
          net,
          totalBuyIn: rec.totalBuyIn,
          isBot: seated?.isBot ?? rec.isBot,
          connected: seated
            ? seated.connected
            : spectating,
          seated: !!seated,
          rebuyCount: room.rebuyCountByName.get(rec.name) || 0,
        };
      })
      .sort((a, b) => b.net - a.net || b.chips - a.chips);

    let legalActions: LegalActions | null = null;
    if (viewerSeat !== null && engine.currentSeat === viewerSeat) {
      legalActions = engine.getLegalActions(viewerSeat);
    }

    const isSpectator =
      viewerSeat === null && room.spectators.has(viewerId);

    let yourRebuyCount = 0;
    let yourSessionChoice: SessionEndChoice | null = null;
    if (viewerSeat !== null) {
      const me = engine.seats.find((s) => s.seat === viewerSeat);
      if (me) yourRebuyCount = room.rebuyCountByName.get(me.name) || 0;
      if (room.sessionEnded && room.sessionVotes.has(viewerSeat)) {
        yourSessionChoice = room.sessionVotes.get(viewerSeat) ?? null;
      }
    }

    const sessionVotes: SessionEndVote[] = room.sessionEnded
      ? this.seatedHumans(room).map((p) => ({
          seat: p.seat,
          name: p.name,
          choice: room.sessionVotes.get(p.seat) ?? null,
        }))
      : [];

    return {
      roomCode: room.code,
      hostId: room.hostId,
      phase: engine.phase,
      settings,
      maxSeats: room.settings.maxSeats,
      smallBlind: settings.smallBlind,
      bigBlind: settings.bigBlind,
      pot: engine.seats.reduce((s, p) => s + p.totalBet, 0),
      sidePots: engine.computeSidePots(),
      communityCards: engine.communityCards,
      seats,
      ranking,
      currentSeat: engine.currentSeat,
      dealerSeat: engine.dealerSeat,
      handNumber: engine.handNumber,
      legalActions,
      yourSeat: viewerSeat,
      chat: room.chat.slice(-40),
      readySeats: [...room.readySeats],
      awaitingReady:
        !room.sessionEnded &&
        engine.phase === 'hand_over' &&
        engine.handNumber > 0,
      youReady:
        viewerSeat !== null ? room.readySeats.has(viewerSeat) : false,
      actionDeadline: room.actionClock?.deadline ?? null,
      actionTimeoutSec: Math.round((room.actionClock?.durationMs ?? ACTION_TIMEOUT_MS) / 1000),
      isSpectator,
      spectatorCount: room.spectators.size,
      micOnSeats,
      sessionEnded: room.sessionEnded,
      sessionEndedBy: room.sessionEndedBy,
      sessionVotes,
      yourSessionChoice,
      sessionVoteMismatch: room.sessionVoteMismatch,
      yourRebuyCount,
      maxRebuys: MAX_REBUYS_PER_SESSION,
    };
  }

  private inferBlindSeats(engine: PokerEngine): { sb: number | null; bb: number | null } {
    if (engine.dealerSeat === null || engine.phase === 'waiting') {
      return { sb: null, bb: null };
    }
    const dealt = engine.seats.filter(
      (p) => p.holeCards.length > 0 || (!p.folded && p.chips >= 0)
    );
    const pool = dealt.length >= 2 ? dealt : engine.seats;
    if (pool.length < 2) return { sb: null, bb: null };
    const next = (from: number) => {
      for (let i = 1; i <= MAX_SEATS; i++) {
        const s = (from + i) % MAX_SEATS;
        if (pool.some((p) => p.seat === s)) return s;
      }
      return from;
    };
    const sb = pool.length === 2 ? engine.dealerSeat : next(engine.dealerSeat);
    const bb = next(sb);
    return { sb, bb };
  }

  private genRoomCode(): string {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    for (let attempt = 0; attempt < 50; attempt++) {
      let code = '';
      for (let i = 0; i < 6; i++) code += chars[Math.floor(Math.random() * chars.length)];
      if (!this.rooms.has(code)) return code;
    }
    return uuidv4().slice(0, 6).toUpperCase();
  }
}
