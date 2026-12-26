(() => {
  const FALLBACK_HOST = '121.4.17.252:18080';
  const botStyles = {
    '资本家': '稳中求进 · 强牌更常加注',
    '土豪': '激进型 · 大额施压',
    '庄家': '均衡型 · 攻守兼备',
    '投资人': '谨慎型 · 精挑起手牌',
    '大亨': '善诈唬 · 弱牌也会抢池',
  };
  function matchLabel(settings) {
    if (!settings.roundHands) return '自由局';
    const title = settings.roundHands === 20 ? '升盲' : '定局';
    return settings.roundHand ? `${title} ${settings.roundHand}/${settings.roundHands} 手`
      : `${settings.roundHands} 手${title}`;
  }
  const AVATAR_ICONS = ['🐾','🎮','🌼','🌙','🔥','⚓','♫','⛰','⛵','☕','⚡','♥'];
  const AVATAR_COLORS = [
    '#2E7D32', '#1565C0', '#6A1B9A', '#C62828',
    '#EF6C00', '#00838F', '#4527A0', '#558B2F',
    '#AD1457', '#37474F', '#5D4037', '#00695C',
  ];
  const PROP_GROUPS = {
    捧场: [
      { id: 'flower', emoji: '🌸', label: '鲜花', color: '#EC407A' },
      { id: 'clap', emoji: '👏', label: '鼓掌', color: '#FFB74D' },
      { id: 'beer', emoji: '🍺', label: '干杯', color: '#FFCA28' },
    ],
    调侃: [
      { id: 'egg', emoji: '🥚', label: '臭鸡蛋', color: '#F4D03F' },
      { id: 'tomato', emoji: '🍅', label: '番茄', color: '#E53935' },
      { id: 'brick', emoji: '🧱', label: '板砖', color: '#8D6E63' },
    ],
  };
  const PROP_OPTIONS = Object.values(PROP_GROUPS).flat();
  /** 竖屏：座位略向内收，避免顶部玩家被椭圆裁切 */
  const SEAT_LAYOUT_PORTRAIT = [
    { left: 50, top: 80 },
    { left: 13, top: 62 },
    { left: 13, top: 30 },
    { left: 50, top: 16 },
    { left: 87, top: 30 },
    { left: 87, top: 62 },
  ];
  /** 横屏：左右拉开，上下留边 */
  const SEAT_LAYOUT_LANDSCAPE = [
    { left: 50, top: 82 },
    { left: 10, top: 76 },
    { left: 16, top: 24 },
    { left: 50, top: 18 },
    { left: 84, top: 24 },
    { left: 90, top: 76 },
  ];

  function isLandscape() {
    try {
      return window.matchMedia('(orientation: landscape)').matches
        || window.innerWidth > window.innerHeight;
    } catch (_) {
      return window.innerWidth > window.innerHeight;
    }
  }

  function seatLayout() {
    return isLandscape() ? SEAT_LAYOUT_LANDSCAPE : SEAT_LAYOUT_PORTRAIT;
  }

  function resolveHost() {
    if (location.protocol.startsWith('http') && location.hostname && location.hostname !== 'localhost') {
      return location.host;
    }
    return FALLBACK_HOST;
  }

  function wsUrl(host) {
    const h = (host || resolveHost()).replace(/\/$/, '');
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    if (h.startsWith('ws://') || h.startsWith('wss://')) {
      return h.endsWith('/ws') ? h : `${h.replace(/\/$/, '')}/ws`;
    }
    return `${proto}//${h}/ws`;
  }

  function httpBase() {
    const h = resolveHost().replace(/^wss?:\/\//, '').replace(/\/ws\/?$/, '');
    return `http://${h}`;
  }

  function avatarUrl(path) {
    if (!path) return '';
    if (path.startsWith('http')) return path;
    return `${httpBase()}${path}`;
  }

  function phaseLabel(phase) {
    return ({
      waiting: '等待中', hand_over: '局间', preflop: '翻前', flop: '翻牌',
      turn: '转牌', river: '河牌', showdown: '摊牌',
    })[phase] || phase || '';
  }

  function actionLabel(a) {
    return ({ fold: '弃', check: '过', call: '跟', raise: '加', all_in: 'ALLIN', blind: '盲' })[a] || a || '';
  }

  function cardHtml(c, mini, best = false) {
    if (!c) return '';
    const label = ({ T: '10', J: 'J', Q: 'Q', K: 'K', A: 'A' })[c.rank] || c.rank;
    const symbol = ({ s: '♠', h: '♥', d: '♦', c: '♣' })[c.suit] || c.suit;
    const red = c.suit === 'h' || c.suit === 'd' ? ' red' : '';
    return `<div class="card${mini ? ' mini' : ''}${red}${best ? ' best' : ''}"><span>${label}</span><span>${symbol}</span></div>`;
  }

  // Evaluate at most 21 combinations, and only when our visible cards change.
  let handKey = '', strength = null;
  function updateStrength(room) {
    const me = recordSeat(room);
    const hole = me?.holeCards;
    const board = room.communityCards;
    if (!$('strengthToggle').checked || !me || me.folded || hole?.length !== 2 ||
        (board.length !== 0 && (board.length < 3 || board.length > 5))) {
      handKey = '';
      strength = null;
    } else {
      const cards = [...board, ...hole];
      const key = cards.map(c => c.rank + c.suit).join('');
      if (handKey !== key) {
        handKey = key;
        const result = board.length ? HandEvaluator.evaluateBestHand(cards) : {
          bestFive: [], label: hole[0].rank === hole[1].rank ? '口袋对子'
            : hole[0].suit === hole[1].suit ? '同花底牌' : '不同花',
        };
        strength = { label: result.label, best: new Set(result.bestFive.map(c => c.rank + c.suit)) };
      }
    }
    $('myHand').classList.toggle('hidden', !strength);
    $('myHand').textContent = strength ? strength.label : '';
  }

  function seatVisualPos(realSeat, yourSeat, maxSeats) {
    const n = maxSeats || 6;
    const pivot = yourSeat != null ? yourSeat : 0;
    const idx = ((realSeat - pivot) % n + n) % n;
    const layout = seatLayout();
    return layout[idx] || layout[0];
  }

  function unlockOrientation() {
    try {
      const o = screen.orientation || screen.mozOrientation || screen.msOrientation;
      if (o && typeof o.unlock === 'function') o.unlock();
    } catch (_) {}
    try {
      if (typeof screen.unlockOrientation === 'function') screen.unlockOrientation();
      if (typeof screen.mozUnlockOrientation === 'function') screen.mozUnlockOrientation();
    } catch (_) {}
  }

  function syncOrientationClass() {
    document.body.classList.toggle('landscape', isLandscape());
    document.body.classList.toggle('portrait', !isLandscape());
  }

  function ringHtml(sec, progress, cls) {
    const urgent = sec <= 5 ? ' urgent' : '';
    const p = Math.max(0, Math.min(1, progress));
    return `<div class="cd-ring ${cls || ''}${urgent}" style="--p:${p}"><span>${sec}</span></div>`;
  }

  function $(id) { return document.getElementById(id); }
  function show(el) { el && el.classList.remove('hidden'); }
  function hide(el) { el && el.classList.add('hidden'); }

  const turnControls = createTurnControls(send, toast);
  let toastTimer = null;
  function toast(msg) {
    const el = $('toast');
    el.textContent = msg;
    show(el);
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => hide(el), 2400);
  }

  const state = {
    host: resolveHost(),
    ws: null,
    connected: false,
    playerId: null,
    room: null,
    liveChat: [],
    roomList: [],
    avatarId: Number(localStorage.getItem('pok_avatarId') || Math.floor(Math.random() * 12)),
    ignoreRoomState: true,
    expectingTable: false,
    propTarget: null,
    propQueue: [],
    propPlaying: false,
    showChat: false,
    showRank: false,
    roomReady: false,
    bubbles: {}, // seat -> text
    bubbleTimers: {},
    cd: { sec: 0, progress: 1 },
    wasMyTurn: false,
    lastPhase: '',
    lastHandNumber: -1,
    lastActions: {},
  };

  function announceActions(room) {
    if (!room?.seats) return;
    room.seats.forEach((s) => {
      const prev = state.lastActions[s.seat];
      if (s.lastAction && s.lastAction !== prev && s.lastAction !== 'blind') {
        const mine = s.seat === room.yourSeat;
          const action = s.lastAction === 'all_in' && !s.allIn ? 'raise' : s.lastAction;
          sfx()?.action(action);
          voice()?.action(action, mine ? '' : s.name);
      }
      state.lastActions[s.seat] = s.lastAction;
    });
  }

  function sfx() { return window.Sfx || null; }
  function voice() { return window.Voice || null; }

  function savePrefs() {
    localStorage.setItem('pok_nickname', $('nick').value.trim());
    localStorage.setItem('pok_lastRoom', $('roomCode').value.trim());
    localStorage.setItem('pok_avatarId', String(state.avatarId));
  }

  function loadPrefs() {
    $('nick').value = localStorage.getItem('pok_nickname') || '';
    $('roomCode').value = localStorage.getItem('pok_lastRoom') || '';
  }

  let connecting = null;
  let reconnectTimer = null;
  let reconnectAttempt = 0;
  let syncTimer = null;
  let pingTimer = null;
  let pingStart = null;
  let latency = null;
  let roomIdentity = null;

  function renderLink() {
    const syncing = !!state.room && state.connected && !state.roomReady;
    const busy = !!connecting || syncing || state.expectingTable;
    const status = connecting ? '连接中…' : syncing ? '正在回桌…'
      : !state.connected ? '已断线' : latency == null ? '已连接' : `${latency} ms`;
    const badge = $('connBadge');
    badge.textContent = status;
    badge.className = `badge ${state.connected ? 'on' : 'off'}`;
    for (const id of ['btnLobbyReconnect', 'btnTableReconnect']) {
      const button = $(id);
      if (!button) continue;
      const table = id === 'btnTableReconnect';
      button.disabled = busy;
      button.classList.toggle('offline', !state.connected);
      button.title = `${status} · ${table ? '重连牌桌' : '重新连接服务器'}`;
      button.textContent = table ? busy ? status : `${status} · 重连`
        : state.connected ? '重新连接' : '立即连接';
    }
    // 断线时保留牌桌画面，待新连接拿到牌局快照后再开放行动。
    for (const id of ['actionBar', 'hostBar']) $(id).inert = !state.roomReady;
  }

  function setConnected(on) {
    state.connected = on;
    if (!on) {
      clearTimeout(syncTimer);
      clearTimeout(pingTimer);
      pingStart = latency = null;
      if (!state.room) {
        roomIdentity = null;
        state.ignoreRoomState = true;
      } else if (state.roomReady) {
        toast('已断线，正在重连');
      }
      state.roomReady = false;
      turnControls.reset();
      updateRecords(state.room);
      state.expectingTable = false;
      if (state.showRank) renderRank();
      closeRebuyModal();
      hidePropPop();
      hideChatPop();
      hide($('botPickModal'));
      if (window.VoiceChat?.isOn()) window.VoiceChat.stop().then(updateMicButton);
    }
    renderLink();
  }

  const preRoomMessages = new Set([
    'ping', 'list_rooms', 'create_room', 'join_room', 'spectate_room', 'reconnect', 'leave_room',
  ]);

  function send(msg) {
    if (!state.connected || state.ws?.readyState !== WebSocket.OPEN) return false;
    if (!state.roomReady && !preRoomMessages.has(msg.type)) return false;
    if (msg.type === 'join_room' || msg.type === 'create_room') {
      roomIdentity = { name: msg.name, avatarId: msg.avatarId, roomCode: msg.roomCode?.trim().toUpperCase() };
    }
    state.ws.send(JSON.stringify(msg));
    return true;
  }

  function scheduleReconnect() {
    if (reconnectTimer || connecting || state.connected) return;
    const delay = Math.min(12000, 1000 * Math.pow(1.6, reconnectAttempt));
    reconnectAttempt += 1;
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null;
      connect().catch(scheduleReconnect);
    }, delay);
  }

  function closeLink() {
    const old = state.ws;
    state.ws = null;
    setConnected(false);
    try { old?.close(); } catch (_) {}
  }

  function watchForRoom() {
    clearTimeout(syncTimer);
    syncTimer = setTimeout(() => {
      toast(state.room ? '回桌超时，正在重试' : '进房超时，请重试');
      closeLink();
      scheduleReconnect();
    }, 8000);
    renderLink();
  }

  function heartbeat() {
    if (!state.connected || document.hidden || pingStart != null) return;
    pingStart = performance.now();
    send({ type: 'ping' });
    // 移动网络切换后 socket 可能一直显示 OPEN。业务消息也能证明连接可用。
    pingTimer = setTimeout(() => {
      if (document.hidden) {
        pingStart = null;
        return;
      }
      closeLink();
      scheduleReconnect();
    }, 8000);
  }

  function connect() {
    if (connecting) return connecting;
    if (state.connected && state.ws?.readyState === WebSocket.OPEN) return Promise.resolve();
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
    if (state.ws) closeLink();
    connecting = new Promise((resolve, reject) => {
      const ws = state.ws = new WebSocket(wsUrl(state.host));
      const fail = (message) => {
        if (ws !== state.ws) return;
        clearTimeout(timer);
        closeLink();
        reject(new Error(message));
        scheduleReconnect();
      };
      const timer = setTimeout(() => fail('连接超时'), 10000);
      ws.onopen = () => {
        if (ws !== state.ws) return;
        clearTimeout(timer);
        setConnected(true);
        heartbeat();
        // 大厅里记住的房号只用于预填。仅恢复用户仍在的房间和原来身份。
        if (state.room && roomIdentity) {
          watchForRoom();
          send({
            ...roomIdentity,
            roomCode: state.room.roomCode,
            type: state.room.isSpectator ? 'spectate_room' : 'reconnect',
            force: false,
          });
        } else {
          reconnectAttempt = 0;
          send({ type: 'list_rooms' });
        }
        resolve();
      };
      ws.onerror = () => fail('连接失败，请检查网络');
      ws.onclose = () => fail('连接已断开');
      ws.onmessage = (ev) => {
        if (ws !== state.ws) return;
        try { onMessage(JSON.parse(ev.data)); } catch (_) { toast('解析消息失败'); }
      };
    }).finally(() => {
      connecting = null;
      renderLink();
    });
    renderLink();
    return connecting;
  }

  function manualReconnect() {
    if (connecting || state.expectingTable || (state.room && state.connected && !state.roomReady)) return;
    if (state.roomReady && !confirm('当前连接正常，重连期间行动倒计时会继续。确认重连？')) return;
    closeLink();
    connect().catch(() => {
      toast('连接失败，正在重试');
      scheduleReconnect();
    });
  }

  function onMessage(data) {
    clearTimeout(pingTimer);
    if (data.type === 'pong' && pingStart != null) {
      latency = Math.round(performance.now() - pingStart);
      renderLink();
    }
    pingStart = null;
    switch (data.type) {
      case 'pong': break;
      case 'error':
        if (state.room && !state.roomReady) {
          goLobby();
          send({ type: 'list_rooms' });
        } else if (state.expectingTable) {
          roomIdentity = null;
          state.ignoreRoomState = true;
        } else if (state.roomReady && state.room) {
          // A rejected action does not trigger a new room snapshot.
          if (turnControls.sent && /加注|跟注|过牌|行动|筹码|ALL IN|动作/.test(data.message || '')) {
            turnControls.reset();
            turnControls.update(state.room, state.playerId);
          }
          if (records.sending) {
            records.sending = false;
            stopAutoReady();
            syncReadyButtons();
          }
        }
        clearTimeout(syncTimer);
        state.expectingTable = false;
        renderLink();
        toast(data.message || '错误');
        break;
      case 'kicked':
        goLobby();
        toast(data.message || '你已被顶号下线');
        break;
      case 'reconnect_conflict':
        if (state.ignoreRoomState || data.roomCode !== roomIdentity?.roomCode) break;
        if (state.room) {
          goLobby();
          send({ type: 'list_rooms' });
          toast('该昵称已在线，请从大厅确认加入');
          break;
        }
        if (confirm(data.message || '该昵称已在线，是否顶号进入？')) {
          state.expectingTable = true;
          watchForRoom();
          send({
            type: 'reconnect',
            roomCode: data.roomCode,
            name: data.name,
            avatarId: state.avatarId,
            force: true,
          });
        } else {
          clearTimeout(syncTimer);
          state.expectingTable = false;
          state.ignoreRoomState = true;
          renderLink();
        }
        break;
      case 'room_list':
        state.roomList = data.rooms || [];
        renderRoomList();
        break;
      case 'room_created':
      case 'joined':
      case 'reconnected':
        if (state.ignoreRoomState || !roomIdentity ||
          (roomIdentity.roomCode && roomIdentity.roomCode !== data.roomCode)) break;
        roomIdentity.roomCode = data.roomCode;
        state.playerId = data.playerId || null;
        break;
      case 'room_state':
        if (state.ignoreRoomState || !roomIdentity?.roomCode ||
            data.state?.roomCode !== roomIdentity.roomCode) break;
        {
          clearTimeout(syncTimer);
          reconnectAttempt = 0;
          const restored = state.room && !state.roomReady;
          const prevPhase = state.lastPhase;
          const prevHand = state.lastHandNumber;
          const wasVoting = !!state.room?.sessionEnded;
          state.room = normalizeRoom(data.state);
          state.roomReady = true;
          updateRecords(state.room);
          turnControls.update(state.room, state.playerId);
          if (state.room.chat?.length) state.liveChat = state.room.chat.slice();
          // 发牌音效 + 开局口播
          if (state.room.handNumber !== prevHand && state.room.handNumber > 0) {
            sfx()?.deal();
            voice()?.startGame();
          } else if (prevPhase && prevPhase !== state.room.phase
            && ['flop', 'turn', 'river'].includes(state.room.phase)) {
            sfx()?.deal();
          }
          // 他人行动口播（根据 lastAction 变化）
          announceActions(state.room);
          state.lastPhase = state.room.phase;
          state.lastHandNumber = state.room.handNumber || 0;

          const myTurn = state.room.yourSeat != null
            && state.room.currentSeat === state.room.yourSeat
            && !!state.room.legalActions;
          if (myTurn && (!state.wasMyTurn || state.room.phase !== prevPhase)) {
            closeRank();
            hide($('historyPanel'));
            hidePropPop();
            hideChatPop();
            closeRebuyModal();
            if (!turnControls.sent) {
              sfx()?.yourTurn();
              voice()?.yourTurn();
            }
          }
          state.wasMyTurn = myTurn;

          window.VoiceChat?.syncSpeaking?.(state.room.seats);
          if (state.expectingTable) {
            state.expectingTable = false;
            $('roomCode').value = state.room.roomCode;
            try { localStorage.setItem('pok_lastRoom', state.room.roomCode); } catch (_) {}
            sfx()?.join();
            goTable();
          }
          renderLink();
          if (restored) toast('已重新连接牌桌');
          if (!$('table').classList.contains('hidden')) {
            renderTable();
            const voting = !!state.room.sessionEnded;
            if (state.room.handNumber !== prevHand) {
              $('rankResult').textContent = '';
              hide($('modalResult'));
            }
            if (voting !== wasVoting) {
              // 服务端通常先发本手结果，再下发表决状态。两者合并到同一个面板。
              hide($('modalResult'));
              hide($('botPickModal'));
              closeRebuyModal();
              if (voting) openRank();
              else {
                closeRank();
                toast(state.room.phase === 'waiting'
                  ? '已开新一局，本桌累计净分保留'
                  : '已选择继续，等待全员准备');
              }
            }
          }
        }
        break;
      case 'hand_result':
        sfx()?.win();
        if (data.result?.winners?.length) {
          voice()?.win(data.result.winners[0].name);
        }
        showResult(data.result);
        break;
      case 'chat':
        state.liveChat = state.liveChat.concat([data.message]).slice(-80);
        sfx()?.chat();
        showSeatBubble(data.message.seat, data.message.text);
        // 用发送者声线播报（对方选 B，我这边就尽量用 B）
        voice()?.speakAs(data.message.text, data.message.voice);
        renderChat();
        break;
      case 'prop':
        sfx()?.prop(data.prop);
        voice()?.prop(
          data.fromName || '',
          PROP_OPTIONS.find((p) => p.id === data.prop)?.label || data.prop,
          data.toName || '',
        );
        queueProp(data);
        break;
      case 'mic':
        window.VoiceChat?.onMicState(data.seat, !!data.on);
        if (state.room?.seats) {
          const seat = state.room.seats.find((s) => s.seat === data.seat);
          if (seat) seat.micOn = !!data.on;
        }
        updateMicButton();
        if (!$('table').classList.contains('hidden')) renderSeatsOnly();
        break;
      case 'voice_chunk':
        if (data.seat !== state.room?.yourSeat) {
          window.VoiceChat?.playChunk(data.data, data.mime);
        }
        break;
      default: break;
    }
  }

  function showSeatBubble(seat, text) {
    if (seat == null) return;
    state.bubbles[seat] = text;
    clearTimeout(state.bubbleTimers[seat]);
    state.bubbleTimers[seat] = setTimeout(() => {
      delete state.bubbles[seat];
      if (!$('table').classList.contains('hidden')) renderSeatsOnly();
    }, 3500);
    if (!$('table').classList.contains('hidden')) renderSeatsOnly();
  }

  function normalizeRoom(raw) {
    const settings = raw.settings || {
      startingChips: 1000,
      smallBlind: raw.smallBlind || 5,
      bigBlind: raw.bigBlind || 10,
      maxRaise: 200,
      maxSeats: raw.maxSeats || 6,
    };
    return {
      ...raw,
      settings,
      phaseLabel: phaseLabel(raw.phase),
      isWaiting: raw.phase === 'waiting' || raw.phase === 'hand_over',
      isHost: !!state.playerId && raw.hostId === state.playerId,
      isSpectator: !!raw.isSpectator,
      spectatorCount: raw.spectatorCount || 0,
      pot: raw.pot || 0,
      communityCards: raw.communityCards || [],
      seats: raw.seats || [],
      ranking: raw.ranking || [],
      readySeats: raw.readySeats || [],
      actionDeadline: raw.actionDeadline || null,
      actionTimeoutSec: raw.actionTimeoutSec || 30,
      legalActions: raw.legalActions || null,
      yourSeat: raw.yourSeat,
      currentSeat: raw.currentSeat,
    };
  }

  function isIos() {
    return /iPad|iPhone|iPod/.test(navigator.userAgent)
      || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  }

  function isStandalone() {
    return window.matchMedia('(display-mode: standalone)').matches
      || navigator.standalone === true;
  }

  function isFs() {
    return !!(document.fullscreenElement || document.webkitFullscreenElement);
  }

  function setImmersive(on) {
    document.body.classList.toggle('immersive', !!on);
    try { localStorage.setItem('pok_immersive', on ? '1' : '0'); } catch (_) {}
    syncOrientationClass();
    if (on) unlockOrientation();
    updateFsButtons();
  }

  function updateFsButtons() {
    const on = document.body.classList.contains('immersive') || isFs();
    ['btnFs', 'btnLobbyFs'].forEach((id) => {
      const el = $(id);
      if (!el) return;
      if (id === 'btnFs') {
        el.classList.toggle('active', on);
        el.textContent = on ? '⛶' : '⛶';
        el.title = on ? '退出沉浸' : '全屏沉浸';
      } else {
        el.textContent = on ? '⛶ 已沉浸（再点退出）' : '⛶ 全屏 / 沉浸模式';
      }
    });
  }

  async function toggleFullscreen() {
    sfx()?.click();
    const on = document.body.classList.contains('immersive');

    if (on) {
      try {
        if (document.exitFullscreen) await document.exitFullscreen();
        else if (document.webkitExitFullscreen) await document.webkitExitFullscreen();
      } catch (_) {}
      setImmersive(false);
      toast('已退出沉浸');
    } else {
      try {
        const el = document.documentElement;
        const req = el.requestFullscreen
          || el.webkitRequestFullscreen
          || el.webkitRequestFullScreen;
        if (req) {
          // 允许横竖屏自由旋转（部分安卓浏览器）
          const p = req.call(el, { navigationUI: 'hide' });
          if (p && typeof p.then === 'function') await p;
        }
      } catch (_) {
        // iOS Safari 往往不支持，改用沉浸布局
      }
      unlockOrientation();
      setImmersive(true);
      if (isIos() && !isStandalone() && !localStorage.getItem('pok_ios_guide_shown')) {
        show($('iosGuide'));
        localStorage.setItem('pok_ios_guide_shown', '1');
      } else if (!isFs()) {
        toast(isIos() ? '已沉浸（可「添加到主屏幕」真全屏）·可横竖屏' : '已全屏/沉浸·可横竖旋转');
      } else {
        toast('已全屏·可横竖旋转');
      }
    }
    updateFsButtons();
  }

  function goLobby() {
    strength = null;
    handKey = '';
    $('seats').replaceChildren();
    $('board').replaceChildren();
    $('myHand').textContent = '';
    $('chatList').replaceChildren();
    $('chatText').value = '';
    for (const timer of Object.values(state.bubbleTimers)) clearTimeout(timer);
    state.bubbles = {};
    state.bubbleTimers = {};
    state.propQueue = [];
    turnControls.reset();
    clearRecords();
    clearTimeout(syncTimer);
    roomIdentity = null;
    state.playerId = null;
    state.room = null;
    state.liveChat = [];
    state.ignoreRoomState = true;
    state.expectingTable = false;
    state.wasMyTurn = false;
    state.lastHandNumber = -1;
    state.lastActions = {};
    show($('lobby'));
    hide($('table'));
    hideChatPop();
    closeRank();
    hide($('modalResult'));
    $('rankResult').textContent = '';
    closeRebuyModal();
    hidePropPop();
    state.showChat = false;
    state.roomReady = false;
    renderLink();
    window.VoiceChat?.stop();
    updateMicButton();
    updateRebuyButton();
  }

  function hideChatPop() {
    hide($('chatPop'));
    hide($('chatMask'));
    state.showChat = false;
  }

  function showChatPop() {
    state.showChat = true;
    closeRank();
    renderChat();
    renderQuickChats();
    const btn = $('btnChat');
    const pop = $('chatPop');
    const rect = btn.getBoundingClientRect();
    const w = Math.min(300, window.innerWidth - 24);
    let left = rect.right - w;
    left = Math.max(12, Math.min(left, window.innerWidth - w - 12));
    let top = rect.bottom + 8;
    if (top + 280 > window.innerHeight) top = Math.max(12, rect.top - 280);
    pop.style.left = `${left}px`;
    pop.style.top = `${top}px`;
    show($('chatMask'));
    show(pop);
  }

  function renderQuickChats() {
    const box = $('quickChats');
    if (!box) return;
    const list = window.QUICK_CHATS || [];
    box.innerHTML = list.map((t, i) =>
      `<button type="button" class="quick-chip" data-i="${i}">${escapeHtml(t)}</button>`
    ).join('');
  }

  function sendChatText(text, closeAfter) {
    const t = (text || '').trim();
    if (!t) return;
    if (!send({
      type: 'chat',
      text: t,
      voice: voice()?.getChatVoice?.(),
    })) return toast('未发送，请在回桌后重试');
    $('chatText').value = '';
    if (closeAfter !== false) hideChatPop();
  }

  function goTable() {
    hide($('lobby'));
    show($('table'));
    // 进桌默认沉浸，更接近 App
    if (localStorage.getItem('pok_immersive') !== '0') {
      setImmersive(true);
    }
    renderTable();
    updateFsButtons();
    updateRebuyButton();
  }

  function calcCountdown() {
    const room = state.room;
    if (!room || !room.actionDeadline) {
      state.cd = { sec: 0, progress: 1, active: false };
      return state.cd;
    }
    const total = (room.actionTimeoutSec || 30) * 1000;
    const left = Math.max(0, room.actionDeadline - Date.now());
    const sec = Math.ceil(left / 1000);
    const progress = total > 0 ? Math.min(1, left / total) : 0;
    state.cd = { sec, progress, active: true };
    return state.cd;
  }

  function tickCountdown() {
    if ($('table').classList.contains('hidden') || !state.room) return;
    const cd = calcCountdown();
    const myTurn = state.roomReady && state.room.yourSeat != null
      && state.room.currentSeat === state.room.yourSeat
      && !!state.room.legalActions;

    if (myTurn && cd.active) {
      show($('turnBanner'));
      const ring = $('bannerRing');
      ring.style.setProperty('--p', String(cd.progress));
      ring.classList.toggle('urgent', cd.sec <= 5);
      $('bannerSec').textContent = String(cd.sec);
    } else {
      hide($('turnBanner'));
    }

    // 更新座位上的倒计时环数字（不整桌重绘，只改环）
    document.querySelectorAll('[data-cd-seat]').forEach((el) => {
      const seat = Number(el.dataset.cdSeat);
      if (state.room.currentSeat === seat && seat !== state.room.yourSeat && cd.active) {
        el.style.setProperty('--p', String(cd.progress));
        el.classList.toggle('urgent', cd.sec <= 5);
        el.querySelector('span').textContent = String(cd.sec);
        el.classList.remove('hidden');
      } else {
        el.classList.add('hidden');
      }
    });
  }

  function renderAvatars() {
    const box = $('avatars');
    box.innerHTML = AVATAR_COLORS.map((color, id) =>
        `<button type="button" class="avatar${id === state.avatarId ? ' active' : ''}" aria-label="头像 ${id+1}" aria-pressed="${id === state.avatarId}" data-id="${id}" style="background:${color}">${AVATAR_ICONS[id]}</button>`
    ).join('');
    box.onclick = (e) => {
      const t = e.target.closest('.avatar');
      if (!t) return;
      state.avatarId = Number(t.dataset.id);
      savePrefs();
      renderAvatars();
      if (state.connected) send({ type: 'set_avatar', avatarId: state.avatarId });
    };
  }

  function roomActionLabel(r) {
    const midHand = r.phase !== 'waiting' && r.phase !== 'hand_over';
    if (midHand || r.joinable === false) return '观战';
    return '加入';
  }

  function renderRoomList() {
    const el = $('roomList');
    if (!state.roomList.length) {
      el.innerHTML = '<div class="muted">暂无房间，先创建一个吧</div>';
      return;
    }
    el.innerHTML = state.roomList.map((r) => `
      <div class="room-item" data-code="${r.roomCode}" title="点按进入">
        <div class="code">${r.roomCode}</div>
        <div class="room-details">${escapeHtml(r.hostName || '')} · ${r.playerCount}/${r.maxSeats} · ${phaseLabel(r.phase)}
          <small>${matchLabel(r)} · 翻前${r.allowPreflopRaise ? '全员可加' : '仅大盲可加'} · 盲注 ${r.smallBlind}/${r.bigBlind} · 上限 ${r.maxRaise}</small>
        </div>
        <div class="room-act">${roomActionLabel(r)}</div>
      </div>
    `).join('');
  }

  function renderSeatsOnly() {
    const room = state.room;
    if (!room) return;
    const cd = calcCountdown();
    const maxSeats = room.settings.maxSeats || 6;
    const bySeat = {};
    room.seats.forEach((s) => { bySeat[s.seat] = s; });
    const pivot = room.yourSeat != null ? room.yourSeat : 0;
    let html = '';
    for (let i = 0; i < maxSeats; i++) {
      const real = (pivot + i) % maxSeats;
      const pos = seatLayout()[i] || seatLayout()[0];
      const s = bySeat[real];
      if (!s) {
        html += `<div class="seat empty" style="left:${pos.left}%;top:${pos.top}%;"><div class="empty-seat">空座</div></div>`;
        continue;
      }
      const turn = s.seat === room.currentSeat ? ' turn' : '';
      const folded = s.folded ? ' folded' : '';
      const color = AVATAR_COLORS[(s.avatarId || 0) % 12];
      const src = avatarUrl(s.avatarUrl);
      const interactive = room.yourSeat != null && room.yourSeat !== real && !room.isSpectator;
      const avTag = interactive ? 'button' : 'span';
      const avAttrs = interactive ? `type="button" aria-label="与${escapeHtml(s.name)}互动"` : '';
      const holes = (s.holeCards && s.holeCards.length)
        ? s.holeCards.map(c => cardHtml(c, true, s.seat === room.yourSeat && strength?.best.has(c.rank + c.suit))).join('')
        : (!s.folded && room.phase !== 'waiting' && room.phase !== 'hand_over'
          ? '<div class="card mini back">?</div><div class="card mini back">?</div>' : '');
      const bubble = state.bubbles[real]
        ? `<div class="bubble">${escapeHtml(state.bubbles[real])}</div>` : '';
      const showCd = room.currentSeat === real && cd.active && real !== room.yourSeat;
      const cdEl = `<div class="cd-ring sm${cd.sec <= 5 ? ' urgent' : ''}${showCd ? '' : ' hidden'}" data-cd-seat="${real}" style="--p:${cd.progress}"><span>${cd.sec}</span></div>`;

      const rmBot = (room.isHost && s.isBot && room.isWaiting)
        ? `<button type="button" class="rm-bot" data-rm-bot="${real}">删AI</button>` : '';
      const speaking = window.VoiceChat?.speakingSeats?.() || [];
      const micOn = !s.isBot && (s.micOn || speaking.includes(real)
        || (real === room.yourSeat && window.VoiceChat?.isOn?.()));
      const micDot = s.isBot ? ''
        : `<span class="mic-dot ${micOn ? 'on' : 'off'}" title="${micOn ? '开麦' : '闭麦'}">${micOn ? '🎤' : '🔇'}</span>`;
      html += `<div class="seat${turn}${folded}" style="left:${pos.left}%;top:${pos.top}%;" data-seat="${real}">
        <div class="seat-stack">
          ${bubble}
          ${cdEl}
          <div class="av-wrap">
            <${avTag} class="av" ${avAttrs} style="background:${color}">${src ? `<img src="${escapeHtml(src)}" alt="">` : AVATAR_ICONS[s.avatarId] || '♠'}
            </${avTag}>
            ${s.isDealer || s.isBigBlind || s.isSmallBlind ? `<span class="badge-s">${s.isDealer ? 'D' : s.isBigBlind ? 'BB' : 'SB'}</span>` : ''}
            ${micDot}
          </div>
          <div class="name">${escapeHtml(displayName(s))}</div>
          <div class="chips">${s.chips}</div>
          ${!s.isBot ? `<div class="mic-tag ${micOn ? 'on' : ''}">${micOn ? '开麦' : '闭麦'}</div>` : ''}
          ${rmBot}
          ${s.bet ? `<div class="bet">注 ${s.bet}</div>` : ''}
          ${s.lastAction ? `<div class="act">${s.lastAction === 'all_in' && !s.allIn ? '封顶' : actionLabel(s.lastAction)}</div>` : ''}
          <div class="holes">${holes}</div>
          ${s.connected === false ? '<div class="act">离线</div>' : ''}
        </div>
      </div>`;
    }
    $('seats').innerHTML = html;
    if (state.propTarget) positionPropPop();
  }

  function escapeHtml(s) {
    return String(s || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  /** 机器人展示名：只加一次（AI），避免旧数据重复 */
  function displayName(s) {
    const n = String((s && s.name) || '');
    if (!s || !s.isBot) return n;
    if (/（AI）$|\(AI\)$/i.test(n)) return n;
    return `${n}（AI）`;
  }

  function renderTable() {
    const room = state.room;
    if (!room) return;
    $('tbRoom').textContent = `房号 ${room.roomCode}`;
    $('tbMeta').textContent = `第 ${room.handNumber || 0} 手 · ${room.phaseLabel}`;
    $('pot').textContent = `${room.phaseLabel} · 底池 ${room.pot}`;
    if (room.settings.roundHands && !room.isWaiting) {
      const progress = document.createElement('small');
      progress.textContent = matchLabel(room.settings) + ' · ' + room.settings.smallBlind + '/' + room.settings.bigBlind;
      $('pot').appendChild(progress);
    }
    updateStrength(room);
    const board = $('board');
    const markup = room.communityCards.length
      ? room.communityCards.map(c => cardHtml(c, false, strength?.best.has(c.rank + c.suit))).join('')
      : '<span class="muted small">公共牌</span>';
    if (board.innerHTML !== markup) {
      const n = board.querySelectorAll('.card').length;
      board.innerHTML = markup;
      if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
        Array.from(board.querySelectorAll('.card')).slice(n).forEach((card, i) => {
          card.animate?.([{ transform: 'perspective(200px) rotateY(90deg)' }, { transform: 'none' }],
            { duration: 210, delay: 70 * i, fill: 'backwards' });
        });
      }
    }

    renderSeatsOnly();
    tickCountdown();

    $('btnVote').classList.toggle('hidden', !room.sessionEnded);
    if (room.sessionEnded) {
      show($('hostBar'));
      for (const id of ['btnAddBot', 'btnStart', 'btnReady', 'btnSitDown']) hide($(id));
      $('hostInfo').textContent = room.sessionVoteMismatch ? '选择不一致，请改选' : '等待入座玩家一致选择';
      $('btnVote').textContent = room.isSpectator ? '查看表决' : '局末表决';
    } else if (room.isWaiting || room.isSpectator) {
      show($('hostBar'));
      if (room.isSpectator) {
        $('hostInfo').textContent = `👁 观战中（围观 ${room.spectatorCount}）· 看不到他人底牌`;
        $('btnAddBot').classList.add('hidden');
        $('btnStart').classList.add('hidden');
        $('btnReady').classList.add('hidden');
        const canSit = room.isWaiting && room.seats.length < (room.settings.maxSeats || 6);
        $('btnSitDown').classList.toggle('hidden', false);
        $('btnSitDown').disabled = !canSit;
        $('btnSitDown').textContent = canSit ? '入座加入牌局' : '等本局结束且有空位';
      } else {
        const playing = room.seats.filter(s => s.chips > 0);
        const progress = room.awaitingReady
          ? `已准备 ${playing.filter(s => room.readySeats.includes(s.seat)).length}/${playing.length} · ` : '';
        const next = room.settings.nextBigBlind;
        const change = next && next !== room.settings.bigBlind ? ` · 下手盲注 ${Math.floor(next/2)}/${next}` : '';
        $('hostInfo').textContent = `${progress}${matchLabel(room.settings)} · 翻前${room.settings.allowPreflopRaise ? '全员可加' : '仅大盲可加'} · 盲注 ${room.settings.smallBlind}/${room.settings.bigBlind} · 每轮共用上限 ${room.settings.maxRaise}${change}`;
        $('btnAddBot').classList.toggle('hidden', !room.isHost);
        $('btnStart').classList.toggle('hidden', !room.isHost || !!room.awaitingReady);
        $('btnReady').classList.toggle('hidden', !room.awaitingReady);
        syncReadyButtons();
        $('btnSitDown').classList.add('hidden');
      }
    } else {
      hide($('hostBar'));
    }
    updateRebuyButton();

    renderChat();
    if (state.showRank) renderRank();
    if (state.showChat) showChatPop();
    else hideChatPop();
  }

  function renderChat() {
    const el = $('chatList');
    el.innerHTML = state.liveChat.map((m) =>
      `<div class="chat-item"><b>${escapeHtml(m.name)}:</b>${escapeHtml(m.text)}</div>`
    ).join('');
    el.scrollTop = el.scrollHeight;
  }

  function openRank() {
    if (!state.room) return;
    stopPayout();
    hide($('historyPanel'));
    hideChatPop();
    hidePropPop();
    hide($('modalResult'));
    state.showRank = true;
    renderRank();
    show($('rankPanel'));
    $('rankScroll').scrollTop = 0;
    $('btnCloseRank').focus({ preventScroll: true });
  }

  function closeRank() {
    state.showRank = false;
    $('rankCopyText')?.remove();
    hide($('rankPanel'));
  }

  const records = {
    code: '', session: 1, hand: 0, entries: [], humans: false, sending: false,
  };

  function clearRecords() {
    stopPayout();
    stopAutoReady();
    records.code = '';
    records.session = 1;
    records.hand = 0;
    records.entries = [];
    records.humans = records.sending = false;
    hide($('historyPanel'));
    hide($('modalResult'));
    closeRank();
    for (const id of ['handList', 'resultBody', 'rankList', 'rankResult', 'rankMine', 'rankMeta', 'rankSummary']) {
      $(id).textContent = '';
    }
  }

  function recordSeat(room) {
    if (!room || room.isSpectator || room.yourSeat == null || !state.playerId) return null;
    return room.seats.find(s => !s.isBot && s.seat === room.yourSeat && s.id === state.playerId);
  }

  function sameBoard(a, b) {
    return a?.length === b.length && b.every((c, i) => c.rank === a[i].rank && c.suit === a[i].suit);
  }

  function updateRecords(room) {
    if (!room) return;
    if (!state.roomReady || room.phase !== 'hand_over' || room.sessionEnded ||
        room.handNumber !== records.hand) stopPayout();
    if (records.code !== room.roomCode) {
      clearRecords();
      records.code = room.roomCode;
    }
    const last = records.entries[0];
    // 重连时可能跳过手号归零的快照。同一手号重新开打或已有不同牌面，计作下一局。
    const replay = last?.session === records.session && last.hand === room.handNumber
      && (!room.isWaiting || !sameBoard(last.board, room.communityCards));
    if (room.handNumber < records.hand || replay) records.session++;
    records.hand = room.handNumber;
    if (!state.roomReady || !room.awaitingReady || room.sessionEnded || room.youReady || replay) {
      records.sending = false;
    }
    if (room.legalActions && room.currentSeat === room.yourSeat) hide($('historyPanel'));
    syncReadyButtons();
    if (!state.roomReady || room.isSpectator || room.sessionEnded || !recordSeat(room)?.chips) {
      stopAutoReady();
    } else {
      $('autoReady').disabled = false;
      scheduleAutoReady();
    }
  }

  function syncReadyButtons() {
    const room = state.room;
    const me = recordSeat(room);
    const eligible = me?.chips > 0 && room.phase === 'hand_over' && room.awaitingReady && !room.sessionEnded;
    const canReady = !!(eligible && state.roomReady && !room.youReady && !records.sending);
    $('btnReady').disabled = !canReady;
    $('btnReady').textContent = room?.youReady ? '已准备' : records.sending ? '准备中…'
      : me?.chips === 0 ? '请先补筹' : '准备';
    $('btnNext').classList.toggle('hidden', !canReady);
    $('btnNext').disabled = !canReady;
    return canReady;
  }

  let readyTimer = null;
  function cancelReadyTimer() {
    clearTimeout(readyTimer);
    readyTimer = null;
    hide($('cancelAuto'));
    hide($('btnStopReady'));
  }

  function stopAutoReady() {
    cancelReadyTimer();
    $('autoReady').checked = false;
    $('autoReady').disabled = !state.roomReady || state.room?.sessionEnded || !recordSeat(state.room)?.chips;
  }

  function scheduleAutoReady() {
    const r = state.room;
    if (document.hidden || !$('autoReady').checked || !syncReadyButtons()) {
      cancelReadyTimer();
      return;
    }
    if (readyTimer !== null) return;
    show($('cancelAuto'));
    show($('btnStopReady'));
    readyTimer = setTimeout(() => {
      cancelReadyTimer();
      if (document.hidden || !$('autoReady').checked || !syncReadyButtons() ||
          r.roomCode !== state.room.roomCode || r.handNumber !== state.room.handNumber ||
          recordSeat(r)?.id !== recordSeat(state.room)?.id) return;
      if (state.showRank || state.showChat || state.propTarget ||
          ['historyPanel','rebuyModal','botPickModal'].some(id => !$(id).classList.contains('hidden'))) {
        scheduleAutoReady();
        return;
      }
      submitReady();
    }, 3000);
  }

  function submitReady() {
    if (!syncReadyButtons() || !send({ type: 'ready' })) return;
    stopPayout();
    records.sending = true;
    cancelReadyTimer();
    syncReadyButtons();
    sfx()?.click();
    hide($('modalResult'));
  }

  function bindRecords() {
    $('handList').onclick = controlReplay;
    $('btnCloseResult').addEventListener('click', stopPayout);
    $('resultBody').onclick = e => {
      if (!e.target.closest('[data-review]')) return;
      openHistory();
      $('handList').querySelector('[data-review="0"]')?.click();
    };
    window.addEventListener('resize', stopPayout);
    window.addEventListener('pagehide', stopPayout);
    $('strengthToggle').checked = localStorage.getItem('pok_strength') !== 'off';
    $('strengthToggle').onchange = () => {
      localStorage.setItem('pok_strength', $('strengthToggle').checked ? 'on' : 'off');
      if (state.room) renderTable();
    };
    $('autoReady').onchange = scheduleAutoReady;
    $('btnStopReady').onclick = $('cancelAuto').onclick = stopAutoReady;
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        stopAutoReady();
        stopPayout();
      }
    });
    $('btnNext').onclick = $('btnReady').onclick = submitReady;
    for (const id of ['showAll', 'showHumans']) {
      $(id).onclick = () => {
        records.humans = id === 'showHumans';
        $('rankCopyText')?.remove();
        $('rankScroll').scrollTop = 0;
        renderRank();
      };
    }
    $('copyRank').onclick = copyRank;
    $('btnHistory').onclick = openHistory;
    $('closeHistory').onclick = () => hide($('historyPanel'));
    $('historyPanel').onclick = e => {
      if (e.target === $('historyPanel')) hide($('historyPanel'));
    };
    document.addEventListener('keydown', e => {
      if (e.key === 'Escape') hide($('historyPanel'));
    });
  }

  // 总榜先排好并列名次，真人筛选只隐藏机器人。缺少记账数据的旧房间不推算净分。
  function rankedRows(room) {
    const list = room.ranking.filter(r => Number.isInteger(r.net) && r.totalBuyIn > 0)
      .sort((a, b) => b.net - a.net || b.chips - a.chips);
    let rank = 0;
    return list.map((r, i) => {
      if (!i || list[i - 1].net !== r.net) rank = i + 1;
      return { r, rank, tied: rank !== i + 1 || list[i + 1]?.net === r.net,
        score: (r.net > 0 ? '+' : '') + r.net };
    });
  }

  function publicName(r, code) {
    const name = r.name.replace(/[\x00-\x1F\x7F-\x9F\u2028-\u202E\u2066-\u2069]/g, ' ').trim();
    if (!name || /:\/\/|收款|付款|支付|转账|二维码|\d{7,}/.test(name)
        || (code && name.toUpperCase().includes(code.toUpperCase()))) return '匿名玩家';
    return name;
  }

  async function copyRank() {
    const room = state.room;
    if (!room || !state.showRank) return;
    const humans = records.humans;
    const rows = rankedRows(room).filter(({ r }) => !humans || !r.isBot);
    if (!rows.length) return;
    const lines = [humans ? 'POK · 本桌累计净分（仅真人，保留总榜名次）' : 'POK · 本桌累计净分'];
    if (!room.isWaiting) lines.push('本手尚未结算，净分暂不含底池中的筹码。');
    for (const { r, rank, tied, score } of rows) {
      lines.push(`${tied ? '并列' : ''}第 ${rank} 名  ${publicName(r, room.roomCode)}${r.isBot ? '（机器人）' : ''}  ${score} 分`);
    }
    const text = lines.join('\n');
    $('rankCopyText')?.remove();
    if (navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(text);
        return toast('战绩已复制');
      } catch (_) { /* 浏览器未授权时允许手动复制。 */ }
    }
    if (!state.showRank || room.roomCode !== state.room?.roomCode || humans !== records.humans) return;
    const field = document.createElement('textarea');
    field.id = 'rankCopyText';
    field.setAttribute('aria-label', '本桌战绩，长按复制');
    field.readOnly = true;
    field.value = text;
    $('rankScroll').prepend(field);
    $('rankScroll').scrollTop = 0;
    field.focus();
    field.select();
    field.setSelectionRange(0, text.length);
    try {
      if (document.execCommand?.('copy')) {
        field.remove();
        return toast('战绩已复制');
      }
    } catch (_) { /* 保留可选文字供长按。 */ }
    toast('战绩已选中，长按文字复制');
  }

  function renderRank() {
    const room = state.room;
    if (!room) return;
    const votes = room.sessionVotes || [];
    const voteLabel = { continue: '准备继续', new_game: '开新一局' };
    const voting = !!room.sessionEnded;
    const all = rankedRows(room);
    const humans = all.filter(({ r }) => !r.isBot);
    const list = records.humans ? humans : all;
    const me = recordSeat(room);
    const mine = me && humans.find(({ r }) => r.seated && r.seat === me.seat && r.name === me.name);
    $('showAll').textContent = `全部 ${all.length}`;
    $('showHumans').textContent = `真人 ${humans.length}`;
    $('showAll').setAttribute('aria-pressed', String(!records.humans));
    $('showHumans').setAttribute('aria-pressed', String(records.humans));
    $('copyRank').disabled = !list.length;
    $('rankMeta').textContent = `房号 ${room.roomCode} · 第 ${room.handNumber || 0} 手${records.humans ? ' · 保留总榜名次' : ''}`;
    $('rankMine').textContent = mine
      ? `我${mine.tied ? '并列' : ''}第 ${mine.rank} 名 · 净分 ${mine.score} · 筹码 ${mine.r.chips}` : '';
    const reason = room.sessionEndedBy == null && room.settings.roundHands > 0
      ? `第 ${room.handNumber} 手结束` : `${room.sessionEndedBy || '有玩家'} 筹码归零`;
    $('rankSummary').textContent = voting ? `${reason}，进入局末表决`
      : room.isWaiting ? '' : '本手尚未结算，底池筹码暂未计入净分';
    $('rankResult').classList.toggle('hidden', !voting);
    $('rankList').innerHTML = list.map(({ r, rank, tied, score }) => {
      const status = r.seated === false ? (r.connected ? '离席观战' : '已离席')
        : r.connected === false ? '离线' : '';
      const vote = voting && votes.find((v) => v.seat === r.seat);
      const cashOut = r.net + r.totalBuyIn - r.chips;
      const color = r.net > 0 ? 'gain' : r.net < 0 ? 'loss' : '';
      return `<li class="rank-item${r === mine?.r ? ' mine' : ''}">
        <span class="rank-no${rank === 1 ? ' first' : ''}">${rank}${tied ? '<small>并列</small>' : ''}</span>
        <div class="rank-player">
          <strong>${escapeHtml(displayName(r))}</strong>
          ${r === mine?.r ? '<span class="rank-self">我</span>' : ''}
          ${status ? `<span>${status}</span>` : ''}
          ${vote ? `<span class="rank-choice">${voteLabel[vote.choice] || '待选择'}</span>` : ''}
        </div>
        <span class="rank-net ${color}">净分 <b>${score}</b></span>
        <div class="rank-stats">
          <span>筹码 ${r.chips}</span><span>总买入 ${r.totalBuyIn}</span>
          <span>已带走 ${cashOut >= 0 ? cashOut : '—'}</span>
          <span>补筹 ${r.rebuyCount ?? '—'} 次</span>
        </div>
      </li>`;
    }).join('') || '<li class="rank-note">暂无积分记录</li>';

    $('sessionVote').classList.toggle('hidden', !voting);
    $('rankPanel').classList.toggle('voting', voting);
    if (!voting) return;
    const seated = room.yourSeat != null && !room.isSpectator;
    const count = votes.filter((v) => v.choice).length;
    const status = !state.roomReady ? '正在重连…'
      : !seated ? '观战中' : room.sessionVoteMismatch ? '选择不一致，请改选'
        : room.yourSessionChoice ? '等待其他玩家，可改选' : '请选择下一步';
    $('voteStatus').textContent = `${count}/${votes.length} 已选择 · ${status}`;
    $('voteActions').classList.toggle('hidden', !seated);
    for (const button of $('voteActions').querySelectorAll('[data-vote]')) {
      const choice = button.dataset.vote;
      const selected = room.yourSessionChoice === choice;
      button.setAttribute('aria-pressed', String(selected));
      button.textContent = (selected ? '✓ ' : '') + voteLabel[choice];
      button.disabled = !state.roomReady || !seated;
    }
    const info = rebuyInfo();
    const canRebuy = state.roomReady && info && !info.chips && !info.maxed;
    $('btnVoteRebuy').classList.toggle('hidden', !canRebuy);
    if (canRebuy) $('btnVoteRebuy').textContent = `补筹 +${info.amount}`;
  }

  const streets = ['preflop', 'flop', 'turn', 'river'];
  const streetNames = ['翻前', '翻牌', '转牌', '河牌', '结算'];
  const faceUp = [0, 3, 4, 5, 5];
  const replayMoves = new Set(['small_blind', 'big_blind', 'check', 'fold', 'call', 'raise', 'all_in', 'cap', 'refund']);
  const replaySources = new Set(['player', 'timeout', 'bot', 'leave', 'system']);
  const validCount = n => Number.isSafeInteger(n) && n >= 0;

  function replayActions(actions) {
    if (!Array.isArray(actions) || actions.length > 512) return [];
    const list = [];
    // A partial or reordered history is misleading. A legacy result still has its summary.
    for (const item of actions) {
      const street = streets.indexOf(item?.phase);
      if (street < 0 || street < list[list.length - 1]?.street || !replayMoves.has(item.action) ||
          !replaySources.has(item.source) || typeof item.name !== 'string' ||
          !validCount(item.seat) || item.seat >= 6 || ![item.paid, item.to, item.pot].every(validCount)) return [];
      const {seat, name, action, paid, to, pot, source} = item;
      list.push({ street, seat, name, action, paid, to, pot, source });
    }
    return list;
  }

  // Statistics reflect only the local window. Gaps, spectators and a new game break a streak.
  function personalTotals(entries) {
    let played = 0, won = 0, best = 0, streak = 0, longest = 0, newer;
    for (const entry of entries) {
      if (entry.spectator || entry.hole.length !== 2) {
        streak = 0;
        continue;
      }
      if (newer?.session !== entry.session || newer.hand !== entry.hand + 1) streak = 0;
      newer = entry;
      played++;
      if (entry.received > 0) {
        won++;
        longest = Math.max(longest, ++streak);
        best = Math.max(best, entry.received);
      } else streak = 0;
    }
    return { played, won, best, longest };
  }

  function personalSummary(entries) {
    const {played, won, best, longest} = personalTotals(entries);
    if (!played) return '';
    return `<section class="personal-summary">
      <div><span>我参与</span><b>${played} 手</b></div>
      <div><span>胜率</span><b>${Math.round(won * 100 / played)}%</b></div>
      <div><span>单手最高</span><b>${best}</b></div>
      <div><span>最长连胜</span><b>${longest} 手</b></div>
      <p>最近 ${entries.length} 手中，我有 ${won} 手分得底池（含平分）。单手最高为分得总额。</p>
    </section>`;
  }

  function handCards(entry, count = 5) {
    const cards = list => list.map(c => cardHtml(c)).join('');
    return `<div class="hand-cards">${count ? cards(entry.board.slice(0, count)) : '<em>尚未翻牌</em>'}
      ${entry.hole.length ? `<span>我的牌</span>${cards(entry.hole)}` : ''}
    </div>`;
  }

  function payouts(entry) {
    return entry.winners.map(w => {
      const pool = w.potIndex == null ? '' : w.potIndex === 0 ? '主池' : '边池 ' + w.potIndex;
      return `<div class="winner"><span>${pool ? '<small>' + pool + '</small>' : ''}${escapeHtml(w.name)} 分得 ${w.amount}</span>
        <span class="muted">${escapeHtml(w.handRank)}</span></div>`;
    }).join('');
  }

  function handDetails(entry, index) {
    const outcome = entry.spectator ? '观战' : !entry.hole.length ? '未参与'
      : entry.folded ? '已弃牌' : entry.received > 0 ? `我分得 ${entry.received}` : '未分得底池';
    return `<div class="hand-line"><b>第 ${entry.hand} 手 · 底池 ${entry.pot}</b><span>${outcome}</span></div>
      ${handCards(entry)}${payouts(entry)}
      ${entry.actions.length ? `<button class="open-review" data-review="${index}">逐步复盘 · ${entry.actions.length} 个动作 <span aria-hidden="true">›</span></button>` : ''}`;
  }

  function moveLabel(move) {
    const {action, paid, to, source} = move;
    const label = {
      small_blind: '小盲 ' + paid, big_blind: '大盲 ' + paid,
      check: '过牌', fold: '弃牌', call: '跟注 ' + paid,
      raise: '加注至 ' + to, cap: '封顶至 ' + to, all_in: '全下至 ' + to,
      refund: '退回 ' + paid,
    }[action];
    const prefix = source === 'timeout' ? '超时' : source === 'leave' ? '离席' : '';
    return prefix + label;
  }

  function replayFrames(entry) {
    const frames = entry.actions.map(move => ({street: move.street, pot: move.pot, move}));
    if (!frames.length) return [];
    // After an early finish the dealer may complete the board without further betting.
    const last = frames[frames.length - 1];
    for (let street = last.street + 1; street < streets.length; street++) {
      if (entry.board.length >= faceUp[street]) frames.push({street, pot: last.pot});
    }
    frames.push({ street: 4, pot: entry.pot });
    return frames;
  }

  function reviewAt(review, step) {
    const entry = records.entries[Number(review.dataset.entry)];
    if (!entry) return;
    const frames = replayFrames(entry);
    const frame = frames[step];
    if (!frame) return;
    review.dataset.step = step;
    const {move, street, pot} = frame;
    for (const button of review.querySelectorAll('[data-jump]')) {
      button.setAttribute('aria-pressed', String(frames[button.dataset.jump]?.street === street));
    }
    review.querySelector('[data-delta="-1"]').disabled = !step;
    review.querySelector('[data-delta="1"]').disabled = step === frames.length - 1;
    review.querySelector('.review-index').textContent = `${step + 1} / ${frames.length}`;
    const live = review.querySelector('.review-current');
    const auto = entry.winners.some(w => w.handRank === '对手弃牌')
      ? '弃牌后补发，胜负已定' : '自动发牌，无需行动';
    let description;
    if (move) {
      const tag = move.source === 'bot' ? ' · AI' : move.seat === entry.mySeat ? ' · 我' : '';
      const cost = ['raise','all_in','cap'].includes(move.action) ? '（再付 ' + move.paid + '）' : '';
      description = `<div class="review-event"><b>${escapeHtml(move.name)}${tag}</b><span>${moveLabel(move)}${cost}</span></div>`;
    } else if (street === 4) description = payouts(entry);
    else description = `<div class="review-event">${auto}</div>`;
    live.innerHTML = `<div class="hand-line"><b>${streetNames[street]}</b><span>底池 ${pot}</span></div>
      ${handCards(entry, faceUp[street])}${description}`;
    const log = review.querySelector('.review-log');
    const history = frames.slice(0, step).reverse().filter(f => f.move);
    log.innerHTML = history.map(f =>
      `<li><span>${streetNames[f.street]}</span><b>${escapeHtml(f.move.name)}</b><span>${moveLabel(f.move)}</span></li>`).join('') ||
      '<li class="review-help">点上方轮次跳转，或点「下一步」逐个查看出牌记录。</li>';
    log.scrollTop = 0;
  }

  function controlReplay(event) {
    const button = event.target.closest('button');
    if (!button || button.disabled) return;
    const list = $('handList');
    const panel = $('historyPanel');
    if (button.hasAttribute('data-review')) {
      const index = Number(button.dataset.review);
      const entry = records.entries[index];
      if (!entry?.actions.length) return;
      const frames = replayFrames(entry);
      const review = document.createElement('section');
      review.className = 'review';
      review.dataset.entry = index;
      review.dataset.scroll = list.scrollTop;
      const tabs = streetNames.map((label, street) => {
        const first = frames.findIndex(f => f.street === street);
        return first < 0 ? '' : `<button data-jump="${first}">${label}</button>`;
      });
      review.innerHTML = `<div class="review-title">
          <button data-close-review>‹ 返回列表</button><b>第 ${entry.hand} 手</b>
        </div>
        <div class="review-tabs">${tabs.join('')}</div>
        <div class="review-current" aria-live="polite"></div>
        <div class="review-controls">
          <button data-delta="-1">上一步</button><span class="review-index"></span><button data-delta="1">下一步</button>
        </div>
        <ol class="review-log" aria-label="之前的动作"></ol>`;
      list.prepend(review);
      panel.classList.add('reviewing');
      list.scrollTop = 0;
      reviewAt(review, 0);
      review.querySelector('[data-close-review]').focus({preventScroll: true});
      return;
    }
    const review = button.closest('.review');
    if (!review) return;
    if (button.hasAttribute('data-close-review')) {
      panel.classList.remove('reviewing');
      review.remove();
      list.scrollTop = Number(review.dataset.scroll);
      list.querySelector(`[data-review="${review.dataset.entry}"]`)?.focus({preventScroll: true});
    } else {
      const step = button.hasAttribute('data-jump') ? Number(button.dataset.jump)
        : Number(review.dataset.step) + Number(button.dataset.delta);
      reviewAt(review, step);
    }
  }

  function openHistory() {
    const room = state.room;
    if (!room) return;
    stopPayout();
    closeRank();
    hideChatPop();
    hidePropPop();
    hide($('modalResult'));
    $('historyPanel').classList.remove('reviewing');
    const settings = room.settings;
    const rule = settings.allowPreflopRaise ? '翻前各位置可加注' : '翻前仅大盲可加注';
    $('historyRules').textContent = `${rule} · 盲注 ${settings.smallBlind}/${settings.bigBlind} · 每轮全桌累计加注上限 ${settings.maxRaise} · ${matchLabel(settings)}`;
    $('handList').innerHTML = personalSummary(records.entries) + (records.entries.map((entry, i) => {
      const heading = records.session > 1 && records.entries[i - 1]?.session !== entry.session
        ? `<p class="hand-session">第 ${entry.session} 局</p>` : '';
      return `${heading}<article>${handDetails(entry, i)}</article>`;
    }).join('') || '<p class="hand-empty">暂无记录，本手结算后可在这里回顾。</p>');
    show($('historyPanel'));
    $('handList').scrollTop = 0;
    $('closeHistory').focus({ preventScroll: true });
  }

  function stopPayout() {
    $('payoutFlight')?.remove();
  }

  function animatePayout(entry) {
    stopPayout();
    if (document.hidden || window.matchMedia('(prefers-reduced-motion: reduce)').matches ||
        !Element.prototype.animate) return;
    const start = $('pot').getBoundingClientRect();
    if (!start.width) return;
    const x = start.left + start.width / 2, y = start.top + start.height / 2;
    const seats = new Set(entry.winners.filter(w => w.amount > 0).map(w => w.seat));
    const layer = document.createElement('div');
    layer.id = 'payoutFlight';
    layer.setAttribute('aria-hidden', 'true');
    const flights = [];
    for (const seat of seats) {
      const end = $('seats').querySelector(`[data-seat="${seat}"] .av`)?.getBoundingClientRect();
      if (!end?.width) continue;
      const dx = end.left + end.width / 2 - x, dy = end.top + end.height / 2 - y;
      for (let i = 0; i < 3; i++) {
        const chip = document.createElement('i');
        chip.style.left = x + 'px';
        chip.style.top = y + 'px';
        layer.append(chip);
        flights.push(chip.animate([
          {transform: 'scale(.5)', opacity: .1},
          {transform: `translate(${dx * .45}px, ${dy * .45 - 26 - i * 5}px) rotate(160deg)`, opacity: 1, offset: .45},
          {transform: `translate(${dx}px, ${dy}px) rotate(330deg) scale(.72)`, opacity: 1, offset: .9},
          {transform: `translate(${dx}px, ${dy}px) scale(.25)`, opacity: 0}
        ], {duration: 480, delay: i * 70, fill: 'both', easing: 'ease-in-out'}).finished);
      }
    }
    if (!flights.length) return;
    $('modalResult').prepend(layer);
    Promise.allSettled(flights).then(() => layer.remove());
  }

  function showResult(result) {
    const room = state.room;
    // Match both new and legacy results to the snapshot just received.
    if (!result || !state.roomReady || !room || room.phase !== 'hand_over' || !room.handNumber ||
        (result.handNumber != null && result.handNumber !== room.handNumber) ||
        result.roomCode !== room.roomCode || !sameBoard(result.communityCards, room.communityCards)) return;
    const previous = records.entries[0];
    if (previous?.session === records.session && previous.hand === room.handNumber) return;
    const me = recordSeat(room);
    const card = ({ rank, suit }) => ({ rank, suit });
    const entry = {
      hand: room.handNumber, session: records.session, pot: result.pot,
      board: room.communityCards.map(card),
      hole: me?.holeCards?.length === 2 ? me.holeCards.map(card) : [],
      mySeat: me?.seat, spectator: !me, folded: !!me?.folded,
      actions: replayActions(result.actions),
      winners: (result.winners || []).filter(w => validCount(w.seat) && validCount(w.amount)).map(w => ({
        seat: w.seat, name: String(w.name), amount: w.amount, handRank: String(w.handRank || ''),
        potIndex: validCount(w.potIndex) ? w.potIndex : null,
        mine: !!me && me.seat === w.seat && me.name === w.name,
      })),
    };
    entry.received = entry.winners.filter(w => w.mine).reduce((sum, w) => sum + w.amount, 0);
    records.entries.unshift(entry);
    if (records.entries.length > 20) records.entries.pop();
    const totals = new Map();
    for (const w of entry.winners) {
      if (!w.amount) continue;
      const key = `${w.seat}:${w.name}`;
      totals.set(key, {...w, amount: w.amount + (totals.get(key)?.amount || 0)});
    }
    $('rankResult').textContent = `底池 ${entry.pot} · ` + [...totals.values()].map(w =>
      `${w.name} 分得 ${w.amount} ${w.handRank}`.trim()
    ).join(' · ');
    hide($('historyPanel'));
    if (room.sessionEnded) return;
    hidePropPop();
    closeRank();
    closeRebuyModal();
    hideChatPop();
    $('resultBody').innerHTML = handDetails(entry, 0);
    syncReadyButtons();
    show($('modalResult'));
    animatePayout(entry);
  }

  function queueProp(ev) {
    state.propQueue.push(ev);
    playProp();
  }

  function playProp() {
    if (state.propPlaying) return;
    const ev = state.propQueue.shift();
    if (!ev || !state.room) return;
    state.propPlaying = true;
    const meta = PROP_OPTIONS.find((p) => p.id === ev.prop) || PROP_GROUPS.调侃[0];
    const from = seatVisualPos(ev.fromSeat, state.room.yourSeat, state.room.settings.maxSeats);
    const to = seatVisualPos(ev.toSeat, state.room.yourSeat, state.room.settings.maxSeats);
    const flight = $('flight');
    const ball = flight.querySelector('.prop-ball');
    $('flightEmoji').textContent = meta.emoji;
    ball.style.background = meta.color;
    hide($('flightBurst'));
    flight.classList.remove('flying', 'hit');
    flight.style.left = `${from.left}%`;
    flight.style.top = `${from.top}%`;
    show(flight);
    requestAnimationFrame(() => {
      flight.classList.add('flying');
      flight.style.left = `${to.left}%`;
      flight.style.top = `${to.top}%`;
    });
    setTimeout(() => {
      flight.classList.add('hit');
      $('flightBurst').textContent = meta.emoji;
      show($('flightBurst'));
    }, 920);
    setTimeout(() => {
      hide(flight);
      flight.classList.remove('flying', 'hit');
      state.propPlaying = false;
      playProp();
    }, 1300);
  }

  async function ensureConnected() {
    if (state.connected && state.ws?.readyState === WebSocket.OPEN) return;
    await connect();
  }

  async function enter(fn) {
    if (state.expectingTable || state.room) return;
    try {
      savePrefs();
      await ensureConnected();
      if (state.expectingTable || state.room) return;
      state.ignoreRoomState = false;
      state.expectingTable = true;
      watchForRoom();
      fn();
    } catch (e) {
      clearTimeout(syncTimer);
      state.expectingTable = false;
      renderLink();
      scheduleReconnect();
      toast(e.message || '操作失败');
    }
  }

  const DEFAULT_VOICE_OPTIONS = [
    ['fallback||zh_f_0', '女声1'],
    ['fallback||zh_f_1', '女声2'],
    ['fallback||zh_f_2', '女声3（软）'],
    ['fallback||zh_m_0', '男声1'],
    ['fallback||zh_m_1', '男声2'],
    ['fallback||zh_m_2', '男声3（沉）'],
  ];

  function fillDefaultVoiceSelect(sel, selectedUri) {
    const cur = selectedUri || 'fallback||zh_f_0';
    sel.innerHTML = DEFAULT_VOICE_OPTIONS.map(([u, l]) =>
      `<option value="${u}" ${u === cur ? 'selected' : ''}>${l}</option>`
    ).join('');
  }

  function refreshVoiceSelect() {
    const sel = $('voiceSelect');
    if (!sel) return;
    const v = voice();
    if (!v) {
      fillDefaultVoiceSelect(sel, sel.value || 'fallback||zh_f_0');
      return;
    }
    try { v.refreshVoices(); } catch (_) {}
    let list = [];
    try { list = v.getVoicesForUi() || []; } catch (_) { list = []; }
    if (!list.length) {
      fillDefaultVoiceSelect(sel, 'fallback||zh_f_0');
      try { v.setVoiceByUri('fallback||zh_f_0'); } catch (_) {}
      return;
    }
    sel.innerHTML = list.map((item) =>
      `<option value="${String(item.uri).replace(/"/g, '&quot;')}" ${item.selected ? 'selected' : ''}>${item.label}</option>`
    ).join('');
  }

  function updateMicButton() {
    const btn = $('btnMic');
    if (!btn) return;
    const on = !!window.VoiceChat?.isOn();
    btn.classList.toggle('on', on);
    btn.textContent = on ? '🎙' : '🎤';
    btn.title = on ? '开麦中（点按闭麦）' : '闭麦（点按开麦）';
  }

  let rebuyLock = false;

  function rebuyInfo() {
    const room = state.room;
    if (!room || room.yourSeat == null || room.isSpectator) return null;
    const me = room.seats.find((s) => s.seat === room.yourSeat);
    if (!me) return null;
    const initial = room.settings.startingChips;
    const amount = Math.max(1, Math.floor(initial / 2));
    const used = room.yourRebuyCount || 0;
    const max = room.maxRebuys || 10;
    const maxed = used >= max;
    // 次数耗尽且已破产，只能在局间确认重置。局中全下不可提前开新局。
    const reset = maxed && me.chips === 0 && (room.isWaiting || room.sessionEnded);
    return { initial, amount, chips: me.chips, used, max, maxed, reset };
  }

  function updateRebuyButton() {
    const btn = $('btnRebuy');
    const info = rebuyInfo();
    btn.disabled = !info;
    if (!info) btn.title = '入座后可补筹';
    else if (info.reset) btn.title = '补筹已满，可开新一局';
    else if (info.maxed) btn.title = `补筹已满 ${info.used}/${info.max}`;
    else btn.title = `补筹 +${info.amount}（${info.used}/${info.max}）`;
    btn.setAttribute('aria-label', btn.title);
    if (!$('rebuyModal').classList.contains('hidden')) {
      // 余额随牌局变化实时更新。操作变成重置时必须重新打开，避免误触。
      if (!info || $('btnRebuyConfirm').dataset.reset !== String(info.reset)) closeRebuyModal();
      else renderRebuy(info);
    }
  }

  function renderRebuy({ initial, amount, chips, used, max, maxed, reset }) {
    $('rebuyTitle').textContent = reset ? '开新一局' : '补筹';
    $('rebuyHint').textContent = reset
      ? '补筹次数已满，开新一局将重置全桌筹码和补筹次数。'
      : maxed ? '本局补筹次数已用完。'
        : `起始筹码 ${initial}，每次补一半${initial % 2 ? '（向下取整）' : ''}`;
    $('rebuyBefore').textContent = chips;
    $('rebuyAfterLabel').textContent = reset ? '新局筹码' : '补筹后';
    $('rebuyAfter').textContent = reset ? initial : maxed ? '—' : chips + amount;
    $('rebuyCount').textContent = `已补 ${used}/${max} 次 · 剩余 ${Math.max(0, max - used)} 次`;
    const confirm = $('btnRebuyConfirm');
    confirm.dataset.reset = String(reset);
    confirm.textContent = reset ? '确认全桌开新一局' : maxed ? '已达上限' : `确认补筹 +${amount}`;
    confirm.disabled = rebuyLock || (maxed && !reset);
  }

  function openRebuyModal() {
    const info = rebuyInfo();
    if (!info) return toast('入座后才能补筹');
    if (!state.roomReady) return toast('正在重连，请稍后再试');
    renderRebuy(info);
    show($('rebuyModal'));
  }

  function closeRebuyModal() {
    hide($('rebuyModal'));
  }

  function hidePropPop() {
    hide($('propPop'));
    hide($('propMask'));
    state.propTarget = null;
  }

  function positionPropPop() {
    const target = state.propTarget;
    const room = state.room;
    if (!target || !room || room.yourSeat == null || room.isSpectator ||
        room.yourSeat === target.seat ||
        !room.seats.some((s) => s.seat === target.seat && s.id === target.id)) {
      return hidePropPop();
    }
    const anchor = $('seats').querySelector(`[data-seat="${target.seat}"] .av`);
    if (!anchor) return hidePropPop();
    const player = room.seats.find(s => s.id === target.id);
    $('propDetails').textContent = `座位 ${target.seat + 1} · 筹码 ${player.chips} · 本轮投入 ${player.bet}` +
      (player.isBot && botStyles[player.name] ? '\n' + botStyles[player.name] : '');
    const rect = anchor.getBoundingClientRect();
    const pop = $('propPop');
    const { width, height } = pop.getBoundingClientRect();
    const center = rect.left + rect.width / 2;
    const left = Math.max(8, Math.min(center - width / 2, window.innerWidth - width - 8));
    const below = rect.top < height + 20 && window.innerHeight - rect.bottom > rect.top;
    const top = below ? rect.bottom + 12 : rect.top - height - 12;
    pop.style.left = `${left}px`;
    pop.style.top = `${Math.max(8, Math.min(top, window.innerHeight - height - 8))}px`;
    pop.classList.toggle('below', below);
    $('propArrow').style.left = `${Math.max(16, Math.min(width - 16, center - left))}px`;
  }

  function openBotPicker() {
    const room = state.room;
    if (!room) return;
    const used = new Set(room.seats.map((s) => s.name));
    const pool = window.BOT_NAME_POOL || [];
    const box = $('botNameList');
    const available = pool.filter((n) => !used.has(n));
    const rows = (available.length ? available : ['神秘人']).map((n) =>
      `<button type="button" data-name="${n}">${n}<small>${botStyles[n] || '均衡型'}</small></button>`
    ).join('');
    box.innerHTML = `${rows}<button type="button" data-name="">随机一个</button>`;
    show($('botPickModal'));
  }

  function bind() {
    $('serverLabel').textContent = state.host;
    $('btnLobbyReconnect').onclick = $('btnTableReconnect').onclick = manualReconnect;
    loadPrefs();
    renderAvatars();
    refreshVoiceSelect();
    window.__pokOnVoicesReady = () => refreshVoiceSelect();
    // 系统声线异步加载
    if (window.speechSynthesis) {
      speechSynthesis.onvoiceschanged = () => refreshVoiceSelect();
    }
    window.VoiceChat?.setSender((msg) => send(msg));
    $('voiceSelect').onchange = (e) => {
      voice()?.unlock?.();
      voice()?.setVoiceByUri(e.target.value);
      voice()?.preview();
    };
    $('btnVoiceNext').onclick = () => {
      sfx()?.click();
      voice()?.unlock?.();
      const next = voice()?.cycleNext();
      refreshVoiceSelect();
      voice()?.preview();
      if (next) toast(`已切换：${next.label || next.name}`);
    };
    $('btnVoicePreview').onclick = () => {
      sfx()?.click();
      voice()?.unlock?.();
      voice()?.preview();
      const hint = voice()?.supportHint?.()
        || '点按试听；小米/华为/QQ 浏览器会自动用网络语音';
      setTimeout(() => toast(hint), 80);
    };
    $('propGrid').innerHTML = Object.entries(PROP_GROUPS).map(([group, items]) =>
      `<span class="prop-group">${group}</span>` + items.map((p) =>
        `<button class="prop-item" type="button" data-id="${p.id}"><span class="pe" aria-hidden="true">${p.emoji}</span>${p.label}</button>`
      ).join('')
    ).join('');

    let allowPreflopRaise = false;
    let roundHands = 0;
    $('matchSelect').onclick = e => {
      const selected = e.target.closest('button[data-hands]');
      if (!selected) return;
      roundHands = Number(selected.dataset.hands);
      for (const btn of $('matchSelect').children) btn.setAttribute('aria-pressed', String(btn === selected));
      previewSettings();
    };
    function previewSettings() {
      const chips = Number($('chips').value);
      const bb = Number($('bb').value);
      const cap = Number($('maxRaise').value);
      for (const btn of $('chipPresets').children) {
        btn.setAttribute('aria-pressed', String(Number(btn.dataset.chips) === chips && bb === 10 && cap === chips / 5));
      }
      const error = !Number.isInteger(chips) || chips < 100 || chips > 100000 ? '起始筹码应为 100 到 100000 的整数'
        : !Number.isInteger(bb) || bb < 2 || bb > 5000 ? '大盲应为 2 到 5000 的整数'
        : !Number.isInteger(cap) || cap < bb || cap > 100000 ? `每轮上限应为 ${bb} 到 100000 的整数` : '';
      $('tablePreview').textContent = error || `筹码 ${chips} · 盲注 ${Math.floor(bb / 2)}/${bb} · 每轮共用上限 ${cap}`;
      $('tablePreview').classList.toggle('invalid', !!error);
      const levels = [1,2,3,4].map(k => Math.min(5000, cap, bb*k));
      $('matchHint').textContent = !roundHands || error ? '' : roundHands === 10
        ? '固定盲注，每 10 手结算表决。继续保留筹码。'
        : `每 5 手一档，大盲 ${levels.join(' → ')}。20 手后表决，继续保留筹码并恢复初始盲注。`;
      return !error;
    }
    $('chipPresets').onclick = e => {
      const btn = e.target.closest('[data-chips]');
      if (!btn) return;
      $('chips').value = btn.dataset.chips;
      $('bb').value = 10;
      $('maxRaise').value = Number(btn.dataset.chips) / 5;
      previewSettings();
    };
    $('raisePolicy').onclick = e => {
      const btn = e.target.closest('[data-policy]');
      if (!btn) return;
      allowPreflopRaise = btn.dataset.policy === 'all';
      for (const item of $('raisePolicy').querySelectorAll('button')) {
        item.setAttribute('aria-pressed', String(item === btn));
      }
    };
    $('btnAdvanced').onclick = () => {
      const closed = $('advanced').classList.toggle('hidden');
      $('btnAdvanced').textContent = closed ? '自定义' : '收起设置';
      $('btnAdvanced').setAttribute('aria-expanded', String(!closed));
    };
    $('advanced').oninput = previewSettings;
    previewSettings();
    $('btnCreate').onclick = () => {
      const name = $('nick').value.trim();
      if (!name) return toast('请填写昵称');
      if (!previewSettings()) return toast($('tablePreview').textContent);
      const options = {
        type: 'create_room', name, avatarId: state.avatarId,
        startingChips: Number($('chips').value),
        bigBlind: Number($('bb').value),
        maxRaise: Number($('maxRaise').value),
        ...(allowPreflopRaise ? { allowPreflopRaise: true } : {}),
        ...(roundHands ? { roundHands } : {}),
      };
      enter(() => send(options));
    };
    $('roomCode').oninput = e => {
      e.target.value = e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, '');
    };
    $('btnJoin').onclick = $('btnWatch').onclick = e => {
      const name = $('nick').value.trim();
      const roomCode = $('roomCode').value.trim().toUpperCase();
      const spectate = e.currentTarget.id === 'btnWatch';
      if (!name) return toast('请先填写昵称');
      if (!/^[A-Z0-9]{6}$/.test(roomCode)) return toast('请输入 6 位房间号');
      enter(() => send({ type: 'join_room', roomCode, name, avatarId: state.avatarId, spectate }));
    };
    $('btnRefresh').onclick = async () => {
      try {
        if (state.connected) send({ type: 'list_rooms' });
        else await connect();
      } catch (e) { scheduleReconnect(); toast(e.message); }
    };
    $('roomList').onclick = (e) => {
      const item = e.target.closest('.room-item');
      if (!item) return;
      const roomCode = item.dataset.code || '';
      const name = $('nick').value.trim();
      if (!roomCode) return;
      $('roomCode').value = roomCode;
      if (!name) return toast('请先填写昵称');
      sfx()?.click();
      enter(() => send({ type: 'join_room', roomCode, name, avatarId: state.avatarId }));
    };
    $('btnFs').onclick = () => toggleFullscreen();
    $('btnLobbyFs').onclick = () => toggleFullscreen();
    $('btnIosImmerse').onclick = () => {
      hide($('iosGuide'));
      setImmersive(true);
      toast('已开启沉浸模式');
    };
    $('btnIosClose').onclick = () => hide($('iosGuide'));
    document.addEventListener('fullscreenchange', updateFsButtons);
    document.addEventListener('webkitfullscreenchange', updateFsButtons);
    $('btnLeave').onclick = () => {
      sfx()?.click();
      if (!confirm('确定离开房间？')) return;
      send({ type: 'leave_room' });
      goLobby();
      if (state.connected) send({ type: 'list_rooms' });
    };
    $('btnAddBot').onclick = () => { sfx()?.click(); openBotPicker(); };
    $('btnSitDown').onclick = () => {
      sfx()?.click();
      send({ type: 'sit_down' });
    };
    $('btnBotPickCancel').onclick = () => hide($('botPickModal'));
    $('botNameList').onclick = (e) => {
      const btn = e.target.closest('button[data-name]');
      if (!btn) return;
      sfx()?.click();
      const name = btn.dataset.name;
      hide($('botPickModal'));
      send(name ? { type: 'add_bot', name } : { type: 'add_bot' });
    };
    $('btnMic').onclick = async () => {
      if (!state.roomReady) return toast('正在重连，请稍后再试');
      sfx()?.click();
      try {
        const on = await window.VoiceChat?.toggle();
        if (on && !state.roomReady) return window.VoiceChat.stop().then(updateMicButton);
        if (state.room?.yourSeat != null && state.room.seats) {
          const me = state.room.seats.find((s) => s.seat === state.room.yourSeat);
          if (me) me.micOn = !!on;
        }
        updateMicButton();
        if (!$('table').classList.contains('hidden')) renderSeatsOnly();
        toast(on ? '已开麦，对面能听到你' : '已闭麦');
      } catch (err) {
        toast(err.message || '麦克风不可用（需 HTTPS 或本机授权）');
        updateMicButton();
      }
    };
    $('btnStart').onclick = () => { sfx()?.click(); send({ type: 'start_game' }); };
    $('btnRebuy').onclick = () => {
      sfx()?.click();
      openRebuyModal();
    };
    $('btnRebuyClose').onclick = () => { sfx()?.click(); closeRebuyModal(); };
    $('rebuyModal').onclick = (e) => {
      if (e.target === $('rebuyModal')) closeRebuyModal();
    };
    $('btnRebuyConfirm').onclick = () => {
      const info = rebuyInfo();
      const btn = $('btnRebuyConfirm');
      if (rebuyLock || !info || btn.disabled || btn.dataset.reset !== String(info.reset)) return;
      if (!state.roomReady || state.ws?.readyState !== WebSocket.OPEN) return toast('正在重连，请稍后再试');
      sfx()?.click();
      rebuyLock = true;
      btn.disabled = true;
      send({ type: 'broke_bonus' });
      toast(info.reset ? '正在开新一局…' : `已申请补筹 +${info.amount}`);
      closeRebuyModal();
      // 不整桌重绘，等 room_state；短暂锁避免连点卡顿
      setTimeout(() => {
        rebuyLock = false;
        updateRebuyButton();
      }, 900);
    };

    // 聊天：底部窄条开关
    $('btnChat').onclick = () => {
      sfx()?.click();
      if (state.showChat) hideChatPop();
      else showChatPop();
    };
    $('chatMask').onclick = () => hideChatPop();
    $('quickChats').onclick = (e) => {
      const chip = e.target.closest('.quick-chip');
      if (!chip) return;
      sfx()?.click();
      const list = window.QUICK_CHATS || [];
      const i = Number(chip.dataset.i);
      sendChatText(list[i] || chip.textContent || '', true);
    };

    $('btnRank').onclick = $('btnVote').onclick = $('btnResultRank').onclick = () => {
      sfx()?.click();
      openRank();
    };
    $('btnCloseRank').onclick = closeRank;
    $('rankPanel').onclick = (e) => {
      if (e.target === $('rankPanel')) closeRank();
    };
    document.addEventListener('keydown', (e) => {
      if (state.showRank && e.key === 'Escape') closeRank();
    });
    $('voteActions').onclick = (e) => {
      const button = e.target.closest('[data-vote]');
      const room = state.room;
      if (!button || !state.roomReady || !room?.sessionEnded || room.isSpectator ||
          room.yourSeat == null || button.dataset.vote === room.yourSessionChoice) return;
      sfx()?.click();
      send({ type: 'session_choice', choice: button.dataset.vote });
    };
    $('btnVoteRebuy').onclick = () => {
      closeRank();
      openRebuyModal();
    };

    $('btnSendChat').onclick = () => {
      sfx()?.click();
      sendChatText($('chatText').value);
    };
    $('chatText').onkeydown = (e) => {
      if (e.key === 'Enter') $('btnSendChat').click();
    };

    $('seats').onclick = (e) => {
      const rm = e.target.closest('[data-rm-bot]');
      if (rm) {
        sfx()?.click();
        const seat = Number(rm.dataset.rmBot);
        if (Number.isFinite(seat) && confirm('确定移除该机器人？')) {
          send({ type: 'remove_bot', seat });
        }
        return;
      }
      const seatEl = e.target.closest('.seat[data-seat]');
      if (!seatEl || !state.room) return;
      if (state.room.isSpectator || state.room.yourSeat == null) return toast('入座后才能使用道具');
      if (!state.roomReady) return toast('正在重连，请稍后再试');
      const seat = Number(seatEl.dataset.seat);
      if (seat === state.room.yourSeat) return;
      const target = state.room.seats.find((s) => s.seat === seat);
      if (!target) return;
      sfx()?.click();
      state.propTarget = { seat, id: target.id };
      $('propTitle').textContent = `与 ${target.name} 互动`;
      show($('propMask'));
      show($('propPop'));
      positionPropPop();
    };
    $('propMask').onclick = () => hidePropPop();
    $('sayGrid').onclick = e => {
      const phrase = e.target.closest('button');
      const target = state.propTarget;
      const player = state.room?.seats.find(s => s.id === target?.id && s.seat === target?.seat);
      if (!phrase || !player || !state.roomReady || state.room.isSpectator) return;
      sendChatText(`@${player.name} ${phrase.textContent}`, false);
      hidePropPop();
    };
    $('propGrid').onclick = (e) => {
      const item = e.target.closest('.prop-item');
      if (!item || state.propTarget == null) return;
      sfx()?.click();
      send({ type: 'throw_prop', toSeat: state.propTarget.seat, prop: item.dataset.id });
      hidePropPop();
    };
    $('btnCloseResult').onclick = () => { sfx()?.click(); hide($('modalResult')); };
    bindRecords();
  }

  bind();
  try { sfx()?.preload(); } catch (_) {}
  syncOrientationClass();

  // 横竖屏切换：解锁方向 + 重排座位
  let orientTimer = null;
  function onOrientChange() {
    unlockOrientation();
    syncOrientationClass();
    clearTimeout(orientTimer);
    orientTimer = setTimeout(() => {
      if (!$('table').classList.contains('hidden') && state.room) {
        renderTable();
      }
    }, 120);
  }
  window.addEventListener('orientationchange', onOrientChange);
  window.addEventListener('resize', onOrientChange);
  document.addEventListener('fullscreenchange', () => {
    unlockOrientation();
    syncOrientationClass();
    updateFsButtons();
  });
  document.addEventListener('webkitfullscreenchange', () => {
    unlockOrientation();
    syncOrientationClass();
    updateFsButtons();
  });

  // 恢复沉浸偏好；独立主屏幕打开默认沉浸
  if (localStorage.getItem('pok_immersive') === '1' || isStandalone()) {
    setImmersive(true);
  }
  updateFsButtons();

  // iOS 需用户手势后解锁音频 + 语音
  document.addEventListener('touchstart', function unlock() {
    try { window.Sfx?.unlock?.(); } catch (_) {}
    try {
      if (window.speechSynthesis) {
        const u = new SpeechSynthesisUtterance('');
        u.volume = 0;
        speechSynthesis.speak(u);
        speechSynthesis.cancel();
      }
    } catch (_) {}
    document.removeEventListener('touchstart', unlock);
  }, { once: true });

  connect().catch(scheduleReconnect);
  setInterval(heartbeat, 10000);
  setInterval(tickCountdown, 200);

  // 手机从后台恢复时立即探测，不能仅凭 WebSocket.OPEN 判断连接可用。
  function onResume() {
    if (document.hidden || connecting) return;
    if (!state.connected || state.ws?.readyState !== WebSocket.OPEN) {
      connect().catch(scheduleReconnect);
    } else {
      heartbeat();
    }
  }
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      clearTimeout(pingTimer);
      pingStart = null;
    } else {
      onResume();
    }
  });
  window.addEventListener('online', onResume);
  window.addEventListener('pageshow', onResume);
})();
