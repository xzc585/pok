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
} from '../protocol.js';
import {
  AVATAR_COUNT,
  DEFAULT_BIG_BLIND,
  DEFAULT_MAX_RAISE,
  DEFAULT_STARTING_CHIPS,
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
  actionTimeout: NodeJS.Timeout | null;
  /** seat -> timer to remove disconnected player in waiting */
  disconnectTimers: Map<number, NodeJS.Timeout>;
  /** 局间准备座位 */
  readySeats: Set<number>;
  /** 断线玩家自动准备定时器 */
  autoReadyTimer: NodeJS.Timeout | null;
  /** 当前行动截止时间 */
  actionDeadline: number | null;
  /** 全员离线后的销毁定时器 */
  emptyOnlineTimer: NodeJS.Timeout | null;
}

const ACTION_TIMEOUT_MS = 30_000;
const ACTION_TIMEOUT_DISC_MS = 8_000;

const BOT_NAMES = [
  '灿哥',
  '垃圾东',
  '垃圾扬',
  '垃圾条',
  '资本家',
];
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

  /** 破产小彩蛋：仅筹码恰好为 0 时发放 100，无支付校验 */
  private brokeBonus(client: ClientConn): void {
    const room = client.roomCode ? this.rooms.get(client.roomCode) : undefined;
    if (!room) {
      this.send(client, { type: 'error', message: '不在房间内' });
      return;
    }
    const seat = room.seatByPlayer.get(client.id);
    if (seat === undefined) {
      this.send(client, { type: 'error', message: '未入座' });
      return;
    }
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p || p.isBot) {
      this.send(client, { type: 'error', message: '无效座位' });
      return;
    }
    // 牌局中不发，避免干扰进行中的一手
    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      this.send(client, { type: 'error', message: '牌局进行中，请等本局结束再补筹' });
      return;
    }
    if (p.chips !== 0) {
      // 正常点击 / 有余额：不给积分（小彩蛋只对破产生效）
      this.send(client, {
        type: 'error',
        message: '账户仍有筹码，本次不发放（扫码仅供娱乐）',
      });
      return;
    }
    p.chips = 100;
    p.folded = false;
    p.allIn = false;
    this.broadcastAll(room);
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

    const code = this.genRoomCode();
    const engine = new PokerEngine();
    engine.smallBlind = smallBlind;
    engine.bigBlind = bigBlind;
    engine.maxRaiseSize = maxRaise;

    const settings: RoomSettings = {
      startingChips,
      smallBlind,
      bigBlind,
      maxRaise,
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
      actionTimeout: null,
      disconnectTimers: new Map(),
      readySeats: new Set(),
      autoReadyTimer: null,
      actionDeadline: null,
      emptyOnlineTimer: null,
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
      list.push({
        roomCode: room.code,
        hostName: host?.name ?? '未知',
        phase: room.engine.phase,
        playerCount: room.engine.seats.length,
        onlineCount: onlineCount + room.spectators.size,
        maxSeats: MAX_SEATS,
        smallBlind: room.settings.smallBlind,
        bigBlind: room.settings.bigBlind,
        maxRaise: room.settings.maxRaise,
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

    const midHand =
      room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over';
    const wantSpectate = spectate || midHand;

    if (this.nameInUse(room, trimmed, client.id)) {
      // 同名已在座位上 → 引导重连
      const seated = room.engine.seats.find((s) => !s.isBot && s.name === trimmed);
      if (seated) {
        this.send(client, {
          type: 'error',
          message: '昵称已在座位上，请用「断线重连」回到原位，或换昵称观战',
        });
        return;
      }
      this.send(client, {
        type: 'error',
        message: '昵称已被占用，请换一个',
      });
      return;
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
      this.send(client, { type: 'error', message: '座位已满，可先观战' });
      return;
    }

    const seat = this.nextFreeSeat(room);
    if (seat < 0) {
      this.send(client, { type: 'error', message: '座位已满，可先观战' });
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

    if (room.engine.currentSeat === seat) {
      this.scheduleBots(room);
      this.scheduleHumanTimeout(room);
    }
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
      this.removeSeat(room, seat, true);
      return;
    }

    // Disconnect: keep seat for reconnect
    p.connected = false;
    if (
      room.engine.phase !== 'waiting' &&
      room.engine.phase !== 'hand_over' &&
      room.engine.currentSeat === seat &&
      !p.folded
    ) {
      const legal = room.engine.getLegalActions(seat);
      if (legal?.check) room.engine.applyAction(seat, 'check');
      else room.engine.applyAction(seat, 'fold');
      this.afterAction(room);
    } else {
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
          this.removeSeat(room, seat, false);
        }
      }
    }, RECONNECT_GRACE_MS);
    room.disconnectTimers.set(seat, timer);
    this.refreshEmptyOnlineWatch(room);
  }

  private removeSeat(room: Room, seat: number, broadcast: boolean): void {
    const p = room.engine.seats.find((s) => s.seat === seat);
    if (!p) return;

    if (room.engine.phase !== 'waiting' && room.engine.phase !== 'hand_over') {
      // mid-hand: fold and mark gone（暂不结算生涯，等真正离席）
      if (!p.folded && room.engine.currentSeat === seat) {
        room.engine.applyAction(seat, 'fold');
      }
      p.folded = true;
      p.connected = false;
      p.chips = 0;
    }

    room.seatByPlayer.delete(p.id);
    room.tokenBySeat.delete(seat);
    const dt = room.disconnectTimers.get(seat);
    if (dt) clearTimeout(dt);
    room.disconnectTimers.delete(seat);

    if (room.engine.phase === 'waiting' || room.engine.phase === 'hand_over') {
      // 离席兑现筹码，战绩保留在 lifetime
      if (!p.isBot) this.recordCashOut(room, p.name, p.chips);
      else this.recordCashOut(room, p.name, p.chips);
      room.engine.seats = room.engine.seats.filter((s) => s.seat !== seat);
      room.readySeats.delete(seat);
    }

    if (room.hostId === p.id) {
      // 房主离席：优先转给在线真人，否则转给离线真人；有人则保留房间
      const nextOnline = room.engine.seats.find((s) => !s.isBot && s.connected);
      const nextAny = room.engine.seats.find((s) => !s.isBot);
      if (nextOnline) room.hostId = nextOnline.id;
      else if (nextAny) room.hostId = nextAny.id;
    }

    // 无人入座且无观战 → 销毁；仅观战仍保留房间
    if (
      room.engine.seats.filter((s) => !s.isBot).length === 0 &&
      room.spectators.size === 0
    ) {
      this.destroyRoom(room);
      return;
    }

    if (broadcast) this.broadcastAll(room);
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
    if (room.actionTimeout) clearTimeout(room.actionTimeout);
    room.actionTimeout = null;
    if (room.autoReadyTimer) clearTimeout(room.autoReadyTimer);
    room.autoReadyTimer = null;
    if (room.emptyOnlineTimer) clearTimeout(room.emptyOnlineTimer);
    room.emptyOnlineTimer = null;
    room.actionDeadline = null;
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
    const free = BOT_NAMES.find((n) => !usedNames.has(n));
    if (free) return free;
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

  private playerReady(client: ClientConn): void {
    if (!client.roomCode) {
      this.send(client, { type: 'error', message: '不在房间中' });
      return;
    }
    const room = this.rooms.get(client.roomCode);
    if (!room) return;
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
      this.send(client, { type: 'error', message: '你没有筹码，无需准备' });
      return;
    }
    room.readySeats.add(seat);
    this.broadcastAll(room);
    this.tryStartAfterReady(room);
  }

  private enterReadyPhase(room: Room): void {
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
      if (room.engine.phase !== 'hand_over') return;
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
    room.actionDeadline = null;
    room.engine.seats = room.engine.seats.filter((p) => p.chips > 0 || !p.isBot);
    room.engine.lastResult = null;
    room.engine.smallBlind = room.settings.smallBlind;
    room.engine.bigBlind = room.settings.bigBlind;
    room.engine.maxRaiseSize = room.settings.maxRaise;
    room.engine.startHand();
    this.broadcastAll(room);
    if (room.engine.lastResult) this.emitHandResult(room);
    this.scheduleBots(room);
    this.scheduleHumanTimeout(room);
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
    this.clearBotTimers(room);
    if (room.actionTimeout) {
      clearTimeout(room.actionTimeout);
      room.actionTimeout = null;
    }
    room.actionDeadline = null;
    this.broadcastAll(room);
    if (room.engine.phase === 'hand_over' && room.engine.lastResult) {
      this.emitHandResult(room);
      this.enterReadyPhase(room);
      return;
    }
    this.scheduleBots(room);
    this.scheduleHumanTimeout(room);
  }

  private emitHandResult(room: Room): void {
    const result = room.engine.lastResult;
    if (!result) return;
    result.roomCode = room.code;
    for (const [, client] of this.clients) {
      if (client.roomCode !== room.code) continue;
      this.send(client, { type: 'hand_result', result });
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

  private scheduleHumanTimeout(room: Room): void {
    if (room.actionTimeout) clearTimeout(room.actionTimeout);
    const seat = room.engine.currentSeat;
    if (seat === null) {
      room.actionDeadline = null;
      return;
    }
    const player = room.engine.seats.find((p) => p.seat === seat);
    if (!player || player.isBot) {
      room.actionDeadline = null;
      return;
    }

    const ms = player.connected ? ACTION_TIMEOUT_MS : ACTION_TIMEOUT_DISC_MS;
    room.actionDeadline = Date.now() + ms;
    this.broadcastAll(room);

    room.actionTimeout = setTimeout(() => {
      if (room.engine.currentSeat !== seat) return;
      const legal = room.engine.getLegalActions(seat);
      if (!legal) return;
      if (legal.check) room.engine.applyAction(seat, 'check');
      else room.engine.applyAction(seat, 'fold');
      this.afterAction(room);
    }, ms);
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
    const showAll = engine.phase === 'showdown' || engine.phase === 'hand_over';
    const blinds = this.inferBlindSeats(engine);

    const seats: PublicSeat[] = [];
    for (let i = 0; i < MAX_SEATS; i++) {
      const p = engine.seats.find((s) => s.seat === i);
      if (!p) continue;
      const isViewer = p.id === viewerId;
      const reveal =
        isViewer ||
        (showAll && !p.folded && p.holeCards.length > 0) ||
        (engine.phase === 'hand_over' &&
          engine.lastResult?.winners.some((w) => w.seat === p.seat));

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
        };
      })
      .sort((a, b) => b.net - a.net || b.chips - a.chips);

    let legalActions: LegalActions | null = null;
    if (viewerSeat !== null && engine.currentSeat === viewerSeat) {
      legalActions = engine.getLegalActions(viewerSeat);
    }

    const isSpectator =
      viewerSeat === null && room.spectators.has(viewerId);

    return {
      roomCode: room.code,
      hostId: room.hostId,
      phase: engine.phase,
      settings: room.settings,
      maxSeats: room.settings.maxSeats,
      smallBlind: room.settings.smallBlind,
      bigBlind: room.settings.bigBlind,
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
        engine.phase === 'hand_over' && engine.handNumber > 0,
      youReady:
        viewerSeat !== null ? room.readySeats.has(viewerSeat) : false,
      actionDeadline: room.actionDeadline,
      actionTimeoutSec: Math.round(ACTION_TIMEOUT_MS / 1000),
      isSpectator,
      spectatorCount: room.spectators.size,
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
