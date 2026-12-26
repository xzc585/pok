// A turn belongs to one player, one hand and one street. Never queue a paid action.
function createTurnControls(send, toast) {
  const $ = id => document.getElementById(id);
  let room, me, legal, street, deadline, sent, pending, target;
  let precheck = false;
  const visible = (el, on) => el.classList.toggle('hidden', !on);
  const action = (key, label, style, detail = '') =>
    `<button class="btn ${style}" data-act="${key}">${label}${detail ? '<small>' + detail + '</small>' : ''}</button>`;

  function submit(payload) {
    if (sent || !legal || document.hidden) return;
    if (!send({type: 'action', ...payload})) {
      reset();
      toast('未连接到牌桌，请重连');
      return;
    }
    sent = true;
    pending = null;
    render();
  }

  function choices() {
    const {minRaise: min, maxRaise: max, callAmount: call} = legal;
    // Protocol amounts are total bets on this street, after calling the current level.
    const level = me.bet + call;
    const pot = room.pot + call;
    const bets = [[min, '最小'], [level + Math.round(pot / 2), '半池'],
      [level + pot, '满池'], [max, '最大']];
    return bets.filter(([n], i) => !i || i === 3 || (n > min && n < max && n !== bets[i - 1][0]));
  }

  function updateRaise(value) {
    if (!legal || sent || pending || !legal.raise) return;
    target = Math.min(legal.maxRaise, Math.max(legal.minRaise, Math.round(value)));
    const cost = target - me.bet;
    $('raiseLabel').textContent = `再付 ${cost} · 余 ${me.chips - cost}`;
    $('raiseSlider').value = target;
    for (const btn of $('raiseOptions').children) {
      btn.setAttribute('aria-pressed', String(Number(btn.dataset.raise) === target));
    }
    for (const b of $('raiseBox').querySelectorAll('[data-step]')) {
      b.disabled = Number(b.dataset.step) < 0 ? target === legal.minRaise : target === legal.maxRaise;
    }
    const btn = $('actBtns').querySelector('[data-act="raise"]');
    if (btn) btn.textContent = raiseLabel() + '至 ' + target;
  }

  function raiseLabel() {
    if (target - me.bet === me.chips) return '全下';
    return target === legal.maxRaise ? '封顶' : '加注';
  }

  function hint() {
    if (sent) return '已出手，等待同步…';
    if (pending) return pending.message;
    if (legal.call && legal.callAmount === me.chips) return '跟注将用完剩余筹码';
    if (!room.seats.some(s => s !== me && !s.folded && !s.allIn && s.chips > 0)) return '其他玩家已全下';
    if (legal.raise || legal.allIn) return `再付 ${target - me.bet} · 剩余 ${me.chips + me.bet - target}`;
    if (room.phase === 'preflop' && !me.isBigBlind && !room.settings.allowPreflopRaise) return '翻牌前仅大盲位可加注';
    return '本轮加注已封顶';
  }

  function canWait() {
    return !!(me && !legal && room.currentSeat != null && room.currentSeat !== me.seat &&
      (!me.lastAction || me.lastAction === 'blind') && room.seats.every(s => s.bet <= me.bet));
  }

  function render() {
    const waiting = canWait();
    visible($('watchBar'), waiting);
    visible($('actionBar'), !!legal);
    if (waiting) {
      $('waitingText').textContent = precheck ? '本轮免费时自动过牌' : '仅本轮有效，遇加注取消';
      $('btnPrecheck').setAttribute('aria-pressed', String(precheck));
      $('btnPrecheck').textContent = precheck ? '取消预选' : '能过则过';
    }
    if (!legal) return;
    const adjustable = !sent && !pending && legal.raise && legal.maxRaise > legal.minRaise;
    visible($('raiseBox'), adjustable);
    visible($('actionNote'), !adjustable);
    visible($('actBtns'), !sent);
    if (!adjustable) $('actionNote').textContent = hint();
    if (sent) return;
    if (pending) {
      // Put cancel where the original tap was, so a double tap cannot confirm.
      const confirm = action('confirm', '确认' + pending.label, pending.label === '弃牌' ? 'danger' : 'gold');
      const cancel = action('cancel', '返回', 'ok');
      $('actBtns').innerHTML = pending.label === '弃牌' ? cancel + confirm : confirm + cancel;
      return;
    }
    const call = legal.callAmount;
    $('actBtns').innerHTML = [
      legal.fold && action('fold', '弃牌', 'danger'),
      legal.check && action('check', '过牌', 'ok'),
      legal.call && action('call', (call === me.chips ? '全下跟注 ' : '跟注 ') + call, 'ok', '本轮共 ' + (me.bet + call)),
      (legal.raise || legal.allIn) && action('raise', raiseLabel() + '至 ' + target, 'gold'),
    ].filter(Boolean).join('');
    if (adjustable) {
      const slider = $('raiseSlider');
      slider.min = legal.minRaise;
      slider.max = legal.maxRaise;
      slider.step = 1;
      $('raiseOptions').innerHTML = choices().map(([amount, label]) =>
        `<button data-raise="${amount}">${label} ${amount}</button>`).join('');
      updateRaise(target);
    }
  }

  function reset() {
    room = me = legal = street = deadline = pending = null;
    precheck = sent = false;
    target = 0;
    render();
  }

  function update(next, playerId) {
    const seat = next.seats.find(s => s.id === playerId && s.seat === next.yourSeat);
    if (!playerId || !seat || seat.isBot || seat.folded || seat.allIn || seat.chips <= 0 ||
        !seat.connected || next.isSpectator || next.sessionEnded ||
        !['preflop','flop','turn','river'].includes(next.phase)) return reset();
    const key = [next.roomCode, next.handNumber, next.phase, playerId, seat.seat].join(':');
    const actions = next.currentSeat === seat.seat ? next.legalActions : null;
    const changed = key !== street || room.currentSeat !== next.currentSeat ||
      (deadline != null && deadline !== next.actionDeadline);
    if (key !== street || me?.bet !== seat.bet || (seat.lastAction && seat.lastAction !== 'blind')) precheck = false;
    if (changed) sent = false;
    if (changed || me.bet !== seat.bet || me.chips !== seat.chips ||
        JSON.stringify(legal) !== JSON.stringify(actions)) {
      pending = null;
      target = actions?.raise ? actions.minRaise : actions?.maxRaise;
    }
    room = next;
    me = seat;
    legal = actions;
    street = key;
    deadline = room.actionDeadline;
    if (precheck && (document.hidden || !canWait())) {
      precheck = false;
      if (!document.hidden && legal?.check && !legal.call && legal.callAmount === 0 &&
          room.seats.every(s => s.bet <= me.bet) && (!deadline || deadline > Date.now())) {
        submit({action: 'check'});
        return;
      }
      if (!document.hidden && room.seats.some(s => s.bet > me.bet)) toast('有人加注，预选已取消');
    }
    render();
  }

  $('btnPrecheck').onclick = () => {
    if (!canWait() || document.hidden) return;
    precheck = !precheck;
    render();
  };
  $('raiseSlider').oninput = e => updateRaise(Number(e.target.value));
  $('raiseBox').onclick = e => {
    const btn = e.target.closest('button');
    if (!btn || btn.disabled) return;
    updateRaise(btn.dataset.step ? target + Number(btn.dataset.step) : Number(btn.dataset.raise));
  };
  $('actBtns').onclick = e => {
    const act = e.target.closest('[data-act]')?.dataset.act;
    if (!act || sent || !legal || document.hidden) return;
    if (act === 'cancel') { pending = null; render(); return; }
    if (act === 'confirm' && pending) return submit(pending.payload);
    if (pending) return;
    if (act === 'fold' && legal.fold && legal.check) {
      pending = {label: '弃牌', message: '现在可以免费过牌，仍要弃牌吗？', payload: {action: 'fold'}};
    } else if (act === 'call' && legal.call && legal.callAmount === me.chips) {
      pending = {label: '跟注', message: `跟注 ${me.chips} 将用完剩余筹码`, payload: {action: 'call'}};
    } else if (act === 'raise' && (legal.raise || legal.allIn)) {
      if (target !== legal.maxRaise) return submit({action: 'raise', amount: target});
      const cost = target - me.bet;
      pending = {label: raiseLabel(), message: `${raiseLabel()}至 ${target} · 再付 ${cost} · 余 ${me.chips - cost}`,
        payload: legal.allIn ? {action: 'all_in'} : {action: 'raise', amount: target}};
    } else if (['call', 'fold', 'check'].includes(act) && legal[act]) return submit({action: act});
    render();
  };
  function background() {
    precheck = false;
    pending = null;
    render();
  }
  window.addEventListener('pagehide', background);
  document.addEventListener('visibilitychange', () => { if (document.hidden) background(); });
  return {update, reset, get sent() { return !!sent; }};
}
