(() => {
  const FALLBACK_HOST = '121.4.17.252:18080';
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

  function cardHtml(c, mini) {
    if (!c) return '';
    const label = ({ T: '10', J: 'J', Q: 'Q', K: 'K', A: 'A' })[c.rank] || c.rank;
    const symbol = ({ s: '♠', h: '♥', d: '♦', c: '♣' })[c.suit] || c.suit;
    const red = c.suit === 'h' || c.suit === 'd' ? ' red' : '';
    return `<div class="card${mini ? ' mini' : ''}${red}"><span>${label}</span><span>${symbol}</span></div>`;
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

  /** 同步加注金额展示（对齐 App：加注至 N + 按钮金额 + 最小/最大） */
  function syncRaiseAmountUi(legal) {
    const amount = Math.round(Number(state.raiseTo) || 0);
    const label = $('raiseLabel');
    if (label) label.textContent = `加注至 ${amount}`;
    const minEl = $('raiseMinLabel');
    const maxEl = $('raiseMaxLabel');
    if (legal) {
      if (minEl) minEl.textContent = `最小 ${Math.round(Number(legal.minRaise) || 0)}`;
      if (maxEl) maxEl.textContent = `最大 ${Math.round(Number(legal.maxRaise) || 0)}`;
    }
    const btn = $('actBtns') && $('actBtns').querySelector('[data-act="raise"]');
    if (btn) btn.textContent = `加注 ${amount}`;
  }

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
    ignoreRoomState: false,
    expectingTable: false,
    propTarget: null,
    raiseTo: 0,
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
        sfx()?.action(s.lastAction);
        voice()?.action(s.lastAction, mine ? '' : s.name);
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

  function setConnected(on) {
    state.connected = on;
    if (!on) {
      state.roomReady = false;
      if (state.showRank) renderRank();
      closeRebuyModal();
      hidePropPop();
    }
    const b = $('connBadge');
    b.textContent = on ? '已连接' : '未连接';
    b.className = `badge ${on ? 'on' : 'off'}`;
  }

  function send(msg) {
    if (!state.ws || state.ws.readyState !== WebSocket.OPEN) return;
    state.ws.send(JSON.stringify(msg));
  }

  let reconnectTimer = null;
  let reconnectAttempt = 0;
  let intentionalClose = false;

  function scheduleReconnect(reason) {
    if (intentionalClose) return;
    if (reconnectTimer) return;
    const delay = Math.min(12000, 1000 * Math.pow(1.6, reconnectAttempt));
    reconnectAttempt += 1;
    console.log('[pok-h5] reconnect in', delay, reason);
    reconnectTimer = setTimeout(async () => {
      reconnectTimer = null;
      try {
        await autoReconnect();
      } catch (e) {
        scheduleReconnect('retry');
      }
    }, delay);
  }

  async function autoReconnect() {
    if (intentionalClose) return;
    if (state.ws && state.ws.readyState === WebSocket.OPEN) return;
    const name = ($('nick').value.trim() || localStorage.getItem('pok_nickname') || '').trim();
    const code = (state.room?.roomCode
      || $('roomCode').value.trim()
      || localStorage.getItem('pok_lastRoom') || '').trim();
    await connect();
    if (name && code && (state.room || code)) {
      state.ignoreRoomState = false;
      send({
        type: 'reconnect',
        roomCode: code,
        name,
        avatarId: state.avatarId,
        force: false,
      });
    } else {
      send({ type: 'list_rooms' });
    }
  }

  function connect() {
    return new Promise((resolve, reject) => {
      if (state.ws && state.ws.readyState === WebSocket.OPEN) {
        resolve();
        return;
      }
      intentionalClose = false;
      const url = wsUrl(state.host);
      console.log('[pok-h5] connecting', url);
      try { if (state.ws) state.ws.close(); } catch (_) {}
      const ws = new WebSocket(url);
      state.ws = ws;
      const timer = setTimeout(() => {
        try { ws.close(); } catch (_) {}
        reject(new Error('连接超时'));
      }, 10000);

      ws.onopen = () => {
        clearTimeout(timer);
        reconnectAttempt = 0;
        setConnected(true);
        resolve();
      };
      ws.onerror = () => {
        clearTimeout(timer);
        setConnected(false);
        reject(new Error('连接失败，请确认能访问服务器 18080'));
      };
      ws.onclose = () => {
        setConnected(false);
        if (!intentionalClose) scheduleReconnect('socket-close');
      };
      ws.onmessage = (ev) => {
        try { onMessage(JSON.parse(ev.data)); } catch (_) { toast('解析消息失败'); }
      };
    });
  }

  function onMessage(data) {
    switch (data.type) {
      case 'pong': break;
      case 'error':
        toast(data.message || '错误');
        state.expectingTable = false;
        break;
      case 'kicked':
        state.ignoreRoomState = true;
        state.room = null;
        goLobby();
        toast(data.message || '你已被顶号下线');
        break;
      case 'reconnect_conflict':
        if (confirm(data.message || '该昵称已在线，是否顶号进入？')) {
          state.expectingTable = true;
          send({
            type: 'reconnect',
            roomCode: data.roomCode,
            name: data.name,
            avatarId: state.avatarId,
            force: true,
          });
        }
        break;
      case 'room_list':
        state.roomList = data.rooms || [];
        renderRoomList();
        break;
      case 'room_created':
      case 'joined':
      case 'reconnected':
        state.playerId = data.playerId || null;
        break;
      case 'room_state':
        if (state.ignoreRoomState) break;
        {
          const prevPhase = state.lastPhase;
          const prevHand = state.lastHandNumber;
          const wasVoting = !!state.room?.sessionEnded;
          state.room = normalizeRoom(data.state);
          state.roomReady = true;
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
          if (myTurn && !state.wasMyTurn) {
            closeRank();
            sfx()?.yourTurn();
            voice()?.yourTurn();
          }
          state.wasMyTurn = myTurn;

          window.VoiceChat?.syncSpeaking?.(state.room.seats);
          if (state.expectingTable) {
            state.expectingTable = false;
            sfx()?.join();
            goTable();
          }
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
    send({
      type: 'chat',
      text: t,
      voice: voice()?.getChatVoice?.(),
    });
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
    const myTurn = state.room.yourSeat != null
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
      `<div class="avatar${id === state.avatarId ? ' active' : ''}" data-id="${id}" style="background:${color}">${id + 1}</div>`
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
        <div class="muted">${escapeHtml(r.hostName || '')} · ${r.playerCount}/${r.maxSeats} · ${phaseLabel(r.phase)}</div>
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
        ? s.holeCards.map((c) => cardHtml(c, true)).join('')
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
            <${avTag} class="av" ${avAttrs} style="background:${color}">${src ? `<img src="${src}" alt="">` : (s.avatarId + 1)}
              ${s.isDealer ? '<span class="badge-s">D</span>' : ''}
            </${avTag}>
            ${micDot}
          </div>
          <div class="name">${escapeHtml(displayName(s))}</div>
          <div class="chips">${s.chips}</div>
          ${!s.isBot ? `<div class="mic-tag ${micOn ? 'on' : ''}">${micOn ? '开麦' : '闭麦'}</div>` : ''}
          ${rmBot}
          ${s.bet ? `<div class="bet">注 ${s.bet}</div>` : ''}
          ${s.lastAction ? `<div class="act">${actionLabel(s.lastAction)}</div>` : ''}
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
    $('pot').textContent = `底池 ${room.pot}`;
    $('board').innerHTML = room.communityCards.length
      ? room.communityCards.map((c) => cardHtml(c)).join('')
      : '<span class="muted small">公共牌</span>';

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
        $('hostInfo').textContent = `盲注 ${room.settings.smallBlind}/${room.settings.bigBlind} · 加注上限 ${room.settings.maxRaise}`;
        $('btnAddBot').classList.toggle('hidden', !room.isHost);
        $('btnStart').classList.toggle('hidden', !room.isHost || !!room.awaitingReady);
        $('btnReady').classList.toggle('hidden', !room.awaitingReady);
        $('btnReady').disabled = !!room.youReady;
        $('btnReady').textContent = room.youReady ? '已准备' : '准备';
        $('btnSitDown').classList.add('hidden');
      }
    } else {
      hide($('hostBar'));
    }
    updateRebuyButton();

    const legal = room.legalActions;
    if (legal) {
      show($('actionBar'));
      const canRaise = !!legal.raise && legal.maxRaise >= legal.minRaise;
      $('raiseBox').classList.toggle('hidden', !canRaise);
      if (canRaise) {
        const sl = $('raiseSlider');
        sl.min = legal.minRaise;
        sl.max = legal.maxRaise;
        sl.step = 5;
        if (!state.raiseTo || state.raiseTo < legal.minRaise || state.raiseTo > legal.maxRaise) {
          state.raiseTo = legal.minRaise;
        }
        sl.value = state.raiseTo;
        syncRaiseAmountUi(legal);
      }
      const btns = [];
      if (legal.fold) btns.push('<button class="btn danger" data-act="fold">弃牌</button>');
      if (legal.check) btns.push('<button class="btn ok" data-act="check">过牌</button>');
      if (legal.call) btns.push(`<button class="btn ok" data-act="call">跟注 ${legal.callAmount}</button>`);
      if (legal.raise) {
        const amt = Math.round(Number(state.raiseTo) || legal.minRaise || 0);
        btns.push(`<button class="btn gold" data-act="raise">加注 ${amt}</button>`);
      }
      if (legal.allIn) btns.push(`<button class="btn danger" data-act="all_in">ALL IN ${legal.maxRaise}</button>`);
      $('actBtns').innerHTML = btns.join('');
    } else {
      hide($('actionBar'));
    }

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
    hide($('rankPanel'));
  }

  function renderRank() {
    const room = state.room;
    if (!room) return;
    const votes = room.sessionVotes || [];
    const voteLabel = { continue: '准备继续', new_game: '开新一局' };
    const voting = !!room.sessionEnded;
    // 与服务端排序一致，同净分按筹码展示，但不拆开并列名次。
    const list = room.ranking.length
      ? room.ranking.slice().sort((a, b) => b.net - a.net || b.chips - a.chips)
      : room.seats;
    const mine = !room.isSpectator && room.yourSeat != null
      ? list.find((r) => r.seat === room.yourSeat) : null;
    const myPlace = mine?.net != null ? list.findIndex((r) => r.net === mine.net) + 1 : null;
    $('rankMeta').textContent = `房号 ${room.roomCode} · 第 ${room.handNumber || 0} 手 · ${list.length} 人`;
    $('rankMine').textContent = myPlace
      ? `我排第 ${myPlace} 名 · 净分 ${mine.net > 0 ? '+' : ''}${mine.net}` : '';
    $('rankSummary').textContent = voting ? `${room.sessionEndedBy || '有玩家'} 筹码归零，进入局末表决`
      : room.isWaiting ? '' : '本手尚未结算，底池筹码暂未计入净分';
    $('rankResult').classList.toggle('hidden', !voting);
    let rank = 0;
    $('rankList').innerHTML = list.map((r, i) => {
      if (!i || list[i - 1].net !== r.net) rank = i + 1;
      const status = r.seated === false ? (r.connected ? '离席观战' : '已离席')
        : r.connected === false ? '离线' : '';
      const vote = voting && votes.find((v) => v.seat === r.seat);
      const sign = r.net > 0 ? '+' : '';
      const color = r.net > 0 ? 'gain' : r.net < 0 ? 'loss' : '';
      return `<li class="rank-item${r === mine ? ' mine' : ''}">
        <span class="rank-no${rank === 1 && r.net != null ? ' first' : ''}">${r.net == null ? '—' : rank}</span>
        <div class="rank-player">
          <strong>${escapeHtml(displayName(r))}</strong>
          ${r === mine ? '<span class="rank-self">我</span>' : ''}
          ${status ? `<span>${status}</span>` : ''}
          ${vote ? `<span class="rank-choice">${voteLabel[vote.choice] || '待选择'}</span>` : ''}
        </div>
        <span class="rank-net ${color}">净分 <b>${sign}${r.net ?? '—'}</b></span>
        <div class="rank-stats">
          <span>筹码 ${r.chips}</span><span>总买入 ${r.totalBuyIn ?? '—'}</span>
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

  function showResult(result) {
    if (!result || !state.room || (result.roomCode && result.roomCode !== state.room.roomCode)) return;
    $('rankResult').textContent = (result.winners || []).map((w) =>
      `${w.name} +${w.amount} ${w.handRank || ''}`
    ).join(' · ');
    if (state.room.sessionEnded) return;
    hidePropPop();
    closeRank();
    closeRebuyModal();
    hideChatPop();
    $('resultBody').innerHTML = (result.winners || []).map((w) =>
      `<div class="winner"><span>${escapeHtml(w.name)} +${w.amount}</span><span class="muted">${escapeHtml(w.handRank || '')}</span></div>`
    ).join('') || '<div class="muted">无结果</div>';
    show($('modalResult'));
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
    if (state.connected) return;
    await connect();
  }

  async function enter(fn) {
    try {
      savePrefs();
      await ensureConnected();
      state.ignoreRoomState = false;
      state.expectingTable = true;
      fn();
      setTimeout(() => { state.expectingTable = false; }, 8000);
    } catch (e) {
      state.expectingTable = false;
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
    if (!state.connected) return toast('正在重连，请稍后再试');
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
      `<button type="button" data-name="${n}">${n}</button>`
    ).join('');
    box.innerHTML = `${rows}<button type="button" data-name="">随机一个</button>`;
    show($('botPickModal'));
  }

  function bind() {
    $('serverLabel').textContent = state.host;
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

    $('btnAdvanced').onclick = () => $('advanced').classList.toggle('hidden');
    $('btnCreate').onclick = () => {
      const name = $('nick').value.trim();
      if (!name) return toast('请填写昵称');
      enter(() => send({
        type: 'create_room',
        name,
        avatarId: state.avatarId,
        startingChips: Number($('chips').value) || 1000,
        bigBlind: Number($('bb').value) || 10,
        maxRaise: Number($('maxRaise').value) || 200,
      }));
    };
    $('btnJoin').onclick = () => {
      const name = $('nick').value.trim();
      const roomCode = $('roomCode').value.trim();
      if (!name || !roomCode) return toast('请填写昵称和房间号');
      // 服务端自动：同名重连/顶号、牌局中观战、空位入座
      enter(() => send({ type: 'join_room', roomCode, name, avatarId: state.avatarId }));
    };
    $('btnRefresh').onclick = async () => {
      try {
        await ensureConnected();
        send({ type: 'list_rooms' });
      } catch (e) { toast(e.message); }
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
      state.ignoreRoomState = true;
      send({ type: 'leave_room' });
      state.room = null;
      state.liveChat = [];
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
      sfx()?.click();
      try {
        const on = await window.VoiceChat?.toggle();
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
    $('btnReady').onclick = () => { sfx()?.click(); send({ type: 'ready' }); };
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
      if (state.ws?.readyState !== WebSocket.OPEN) return toast('正在重连，请稍后再试');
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

    $('raiseSlider').oninput = (e) => {
      state.raiseTo = Number(e.target.value);
      syncRaiseAmountUi(state.room?.legalActions);
    };
    $('raiseBox').onclick = (e) => {
      const t = e.target.closest('[data-raise]');
      if (!t || !state.room?.legalActions) return;
      const legal = state.room.legalActions;
      const pot = state.room.pot || 0;
      let v = state.raiseTo;
      if (t.dataset.raise === 'half') v = Math.round(pot * 0.5);
      if (t.dataset.raise === 'pot') v = pot;
      if (t.dataset.raise === 'max') v = legal.maxRaise;
      state.raiseTo = Math.max(legal.minRaise, Math.min(legal.maxRaise, v));
      $('raiseSlider').value = state.raiseTo;
      syncRaiseAmountUi(legal);
    };
    $('actBtns').onclick = (e) => {
      const btn = e.target.closest('[data-act]');
      if (!btn) return;
      const act = btn.dataset.act;
      // 口播交给 room_state 的 lastAction，避免重复
      sfx()?.action(act);
      if (act === 'raise') send({ type: 'action', action: 'raise', amount: state.raiseTo });
      else send({ type: 'action', action: act });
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
      if (!state.connected) return toast('正在重连，请稍后再试');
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
    $('propGrid').onclick = (e) => {
      const item = e.target.closest('.prop-item');
      if (!item || state.propTarget == null) return;
      sfx()?.click();
      send({ type: 'throw_prop', toSeat: state.propTarget.seat, prop: item.dataset.id });
      hidePropPop();
    };
    $('btnCloseResult').onclick = () => { sfx()?.click(); hide($('modalResult')); };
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

  connect().then(() => send({ type: 'list_rooms' })).catch(() => scheduleReconnect('boot'));
  setInterval(() => { if (state.connected) send({ type: 'ping' }); }, 20000);
  setInterval(tickCountdown, 200);

  // 切后台回来自动重连（手机高频场景）
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') {
      if (!state.connected) scheduleReconnect('visible');
      else send({ type: 'ping' });
    }
  });
  window.addEventListener('online', () => scheduleReconnect('online'));
  window.addEventListener('pageshow', () => {
    if (!state.connected) scheduleReconnect('pageshow');
  });
})();
