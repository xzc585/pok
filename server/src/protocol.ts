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
  /** 该座位真人是否开麦（AI 恒为 false） */
  micOn: boolean;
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
  /** 0 自由局、10 固定盲注、20 每 5 手升盲。 */
  roundHands?: number;
  /** 本轮进度，0 表示尚未开始。 */
  roundHand?: number;
  baseBigBlind?: number;
  nextBigBlind?: number;
  startingChips: number;
  smallBlind: number;
  bigBlind: number;
  maxRaise: number;
  /** 开启后翻前各位置均可加注，仍受本街累计上限约束。 */
  allowPreflopRaise: boolean;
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
  /** 本会话已补筹次数（新局清零；初始买入不计） */
  rebuyCount?: number;
}

/** 每人每会话最多补筹次数（全员一致「开新一局」后清零） */
export const MAX_REBUYS_PER_SESSION = 10;

/** 会话结束后的去向表决 */
export type SessionEndChoice = 'continue' | 'new_game';

export interface SessionEndVote {
  seat: number;
  name: string;
  /** null=尚未选择 */
  choice: SessionEndChoice | null;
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
  /** 当前开麦座位列表（便于客户端同步） */
  micOnSeats: number[];
  /**
   * 会话结束：任一入座真人筹码归零（本手结算后确认）后为 true。
   * AI 归零不触发。结束后停止自动开下一手，弹出排行榜；
   * 入座真人表决「准备继续」或「开新一局」，须全员一致才生效。
   */
  sessionEnded: boolean;
  /** 触发结束的真人昵称（便于 UI 提示） */
  sessionEndedBy?: string | null;
  /** 入座真人表决列表（含未选） */
  sessionVotes: SessionEndVote[];
  /** 当前观者的选择 */
  yourSessionChoice: SessionEndChoice | null;
  /** 全员已选但选择不一致 */
  sessionVoteMismatch: boolean;
  /** 当前观者本会话已补筹次数 */
  yourRebuyCount: number;
  /** 每人每会话补筹上限 */
  maxRebuys: number;
  message?: string;
  /** @deprecated use settings */
  maxSeats?: number;
  smallBlind?: number;
  bigBlind?: number;
}

/** 仅用于已结算的手牌。每项为公开动作，不能包含私有牌或连接信息。 */
export interface HandAction {
  phase: 'preflop' | 'flop' | 'turn' | 'river';
  seat: number;
  name: string;
  action: PlayerActionType | 'small_blind' | 'big_blind' | 'cap' | 'refund';
  /** 这次实际投入，退款为退回的正数。 */
  paid: number;
  /** 操作后的本轮投入和整手底池。 */
  to: number;
  pot: number;
  source: 'player' | 'timeout' | 'bot' | 'leave' | 'system';
}

export interface HandResultWinner {
  /** 0 是主池，后续按边池顺序递增。同池平分时相同。 */
  potIndex?: number;
  seat: number;
  name: string;
  amount: number;
  handRank: string;
  holeCards: Card[];
}

export interface HandResultPayload {
  roomCode: string;
  handNumber?: number;
  /** 旧房间和超长对局可以不提供动作。提供时一定是完整的一手。 */
  actions?: HandAction[];
  winners: HandResultWinner[];
  communityCards: Card[];
  pot: number;
}

export interface CreateRoomOptions {
  roundHands?: number;
  startingChips?: number;
  bigBlind?: number;
  maxRaise?: number;
  /** 仅显式 true 开启。旧客户端默认翻前仅大盲可加注。 */
  allowPreflopRaise?: boolean;
}

export type ClientMessage =
  | ({
      type: 'create_room';
      name: string;
      avatarId?: number;
    } & CreateRoomOptions)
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
  /**
   * 会话结束后入座真人表决（可改选）。
   * 全员一致 continue → 进入准备继续本会话；
   * 全员一致 new_game → 重置筹码/补筹次数后回等待开局；
   * 不一致则保持排行榜，提示统一选择。
   */
  | { type: 'session_choice'; choice: SessionEndChoice }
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
  /** 补筹：入座后按本桌起始筹码的一半补充，服务端向下取整（娱乐用，无真实支付） */
  | { type: 'broke_bonus' }
  | { type: 'ping' };

/** 大厅可见的在线房间摘要 */
export interface RoomListItem {
  roundHands?: number;
  roundHand?: number;
  roomCode: string;
  hostName: string;
  phase: GamePhase;
  playerCount: number;
  onlineCount: number;
  maxSeats: number;
  smallBlind: number;
  bigBlind: number;
  maxRaise: number;
  allowPreflopRaise: boolean;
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
  '资本家',
  '土豪',
  '庄家',
  '投资人',
  '大亨',
] as const;
