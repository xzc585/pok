export type Suit = 's' | 'h' | 'd' | 'c';
export type Rank =
  | '2'
  | '3'
  | '4'
  | '5'
  | '6'
  | '7'
  | '8'
  | '9'
  | 'T'
  | 'J'
  | 'Q'
  | 'K'
  | 'A';

export interface Card {
  rank: Rank;
  suit: Suit;
}

export type GamePhase =
  | 'waiting'
  | 'preflop'
  | 'flop'
  | 'turn'
  | 'river'
  | 'showdown'
  | 'hand_over';

export type PlayerActionType = 'fold' | 'check' | 'call' | 'raise' | 'all_in';

export type PropType = 'egg' | 'tomato' | 'flower' | 'clap' | 'beer' | 'brick';

export const PROP_TYPES: PropType[] = ['egg', 'tomato', 'flower', 'clap', 'beer', 'brick'];
export const AVATAR_COUNT = 12;

/** Sensible room defaults */
export const DEFAULT_STARTING_CHIPS = 1000;
export const DEFAULT_BIG_BLIND = 10;
export const DEFAULT_MAX_RAISE = 200;
export const MAX_SEATS = 6;

export interface LegalActions {
  fold: boolean;
  check: boolean;
  call: boolean;
  callAmount: number;
  raise: boolean;
  minRaise: number;
  maxRaise: number;
  allIn: boolean;
}

export interface PublicSeat {
  seat: number;
  id: string;
  name: string;
  avatarId: number;
  /** 自定义头像相对路径，如 /avatars/xxx.jpg */
  avatarUrl?: string | null;
  isBot: boolean;
  chips: number;
  bet: number;
  folded: boolean;
  allIn: boolean;
  connected: boolean;
  isDealer: boolean;
  isSmallBlind: boolean;
  isBigBlind: boolean;
  holeCards?: Card[];
  lastAction?: PlayerActionType | 'blind' | null;
}

export interface SidePotInfo {
  amount: number;
  eligibleSeats: number[];
}

export interface RoomSettings {
  startingChips: number;
  smallBlind: number;
  bigBlind: number;
  maxRaise: number;
  maxSeats: number;
}

export interface RankingEntry {
  /** 当前座位；未入座 / 已离开为 -1 */
  seat: number;
  name: string;
  avatarId: number;
  /** 当前桌上筹码（未入座为 0） */
  chips: number;
  /** 房间生涯净分 = 兑现 + 当前筹码 - 累计买入 */
  net: number;
  /** 累计买入（含每次入座 / 重买） */
  totalBuyIn: number;
  isBot: boolean;
  connected: boolean;
  /** 是否正在座位上 */
  seated: boolean;
}

/** 发送者声线信息（接收端按此选本地 TTS，尽量还原对方音色） */
export interface ChatVoice {
  /** 稳定档位：zh_f_0 / zh_m_1 等 */
  key?: string;
  name?: string;
  locale?: string;
  id?: string;
  gender?: 'female' | 'male' | 'unknown';
}

export interface ChatMessage {
  id: string;
  seat: number;
  name: string;
  avatarId: number;
  text: string;
  ts: number;
  /** 发送者选择的声线 */
  voice?: ChatVoice;
}

export interface RoomStatePayload {
  roomCode: string;
  hostId: string;
  phase: GamePhase;
  settings: RoomSettings;
  pot: number;
  sidePots: SidePotInfo[];
  communityCards: Card[];
  seats: PublicSeat[];
  ranking: RankingEntry[];
  currentSeat: number | null;
  dealerSeat: number | null;
  handNumber: number;
  legalActions: LegalActions | null;
  yourSeat: number | null;
  chat: ChatMessage[];
  /** 局间准备：已点准备的座位 */
  readySeats: number[];
  /** 是否处于「下一局需全员准备」阶段 */
  awaitingReady: boolean;
  youReady: boolean;
  /** 当前行动截止时间戳 ms，无行动则为 null */
  actionDeadline: number | null;
  /** 行动总时长秒，便于客户端画进度环 */
  actionTimeoutSec: number;
  /** 当前连接是否为观战（未入座） */
  isSpectator: boolean;
  /** 观战人数 */
  spectatorCount: number;
  message?: string;
  /** @deprecated use settings */
  maxSeats?: number;
  smallBlind?: number;
  bigBlind?: number;
}

export interface HandResultWinner {
  seat: number;
  name: string;
  amount: number;
  handRank: string;
  holeCards: Card[];
}

export interface HandResultPayload {
  roomCode: string;
  winners: HandResultWinner[];
  communityCards: Card[];
  pot: number;
}

export interface CreateRoomOptions {
  startingChips?: number;
  bigBlind?: number;
  maxRaise?: number;
}

export type ClientMessage =
  | {
      type: 'create_room';
      name: string;
      avatarId?: number;
      startingChips?: number;
      bigBlind?: number;
      maxRaise?: number;
    }
  | {
      type: 'join_room';
      roomCode: string;
      name: string;
      avatarId?: number;
      /** true=观战入房（牌局中也可进） */
      spectate?: boolean;
    }
  | {
      type: 'spectate_room';
      roomCode: string;
      name: string;
      avatarId?: number;
    }
  /** 观战者入座开打（有空位且局间/等待中） */
  | { type: 'sit_down' }
  | {
      type: 'reconnect';
      roomCode: string;
      name: string;
      avatarId?: number;
      /** 顶号：已有同名在线连接时强制接管 */
      force?: boolean;
    }
  | { type: 'leave_room' }
  | { type: 'list_rooms' }
  | { type: 'add_bot'; name?: string }
  | { type: 'remove_bot'; seat: number }
  /** 开麦/闭麦状态 */
  | { type: 'mic'; on: boolean }
  /** 语音聊天分片（base64，不含 data: 前缀） */
  | { type: 'voice_chunk'; data: string; mime?: string }
  | { type: 'start_game' }
  | { type: 'ready' }
  | { type: 'action'; action: PlayerActionType; amount?: number }
  | { type: 'set_avatar'; avatarId: number }
  | {
      type: 'upload_avatar';
      /** jpeg/png base64，不含 data: 前缀 */
      data: string;
      mime?: string;
    }
  | { type: 'chat'; text: string; voice?: ChatVoice }
  | { type: 'throw_prop'; toSeat: number; prop: PropType }
  /** 破产小彩蛋：仅筹码为 0 时可领取 100（无真实支付） */
  | { type: 'broke_bonus' }
  | { type: 'ping' };

/** 大厅可见的在线房间摘要 */
export interface RoomListItem {
  roomCode: string;
  hostName: string;
  phase: GamePhase;
  playerCount: number;
  onlineCount: number;
  maxSeats: number;
  smallBlind: number;
  bigBlind: number;
  maxRaise: number;
  joinable: boolean;
  /** 是否可观战（有人在线即可） */
  spectatable: boolean;
}

export type ServerMessage =
  | { type: 'room_state'; state: RoomStatePayload }
  | { type: 'hand_result'; result: HandResultPayload }
  | { type: 'error'; message: string }
  | { type: 'pong' }
  | { type: 'room_list'; rooms: RoomListItem[] }
  | {
      type: 'room_created';
      roomCode: string;
      playerId: string;
    }
  | {
      type: 'joined';
      roomCode: string;
      playerId: string;
    }
  | {
      type: 'reconnected';
      roomCode: string;
      playerId: string;
    }
  | {
      type: 'reconnect_conflict';
      roomCode: string;
      name: string;
      message: string;
    }
  | { type: 'kicked'; message: string }
  | { type: 'chat'; message: ChatMessage }
  | {
      type: 'prop';
      fromSeat: number;
      toSeat: number;
      prop: PropType;
      fromName: string;
      toName: string;
      ts: number;
    }
  | {
      type: 'mic';
      seat: number;
      name: string;
      on: boolean;
    }
  | {
      type: 'voice_chunk';
      seat: number;
      name: string;
      data: string;
      mime: string;
      ts: number;
    };

/** 可选机器人昵称 */
export const BOT_NAME_POOL = [
  '灿哥',
  '垃圾东',
  '垃圾扬',
  '垃圾条',
  '资本家',
] as const;
