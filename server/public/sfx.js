/** 音效：Web Audio 合成，单 HTML 无需外部 wav */
const Sfx = (() => {
  let enabled = true;
  let ctx = null;

  function ac() {
    if (!ctx) {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return null;
      ctx = new AC();
    }
    if (ctx.state === 'suspended') ctx.resume().catch(() => {});
    return ctx;
  }

  function tone(freq, dur, type, vol, when) {
    const c = ac();
    if (!c || !enabled) return;
    const t0 = (when != null ? when : c.currentTime);
    const o = c.createOscillator();
    const g = c.createGain();
    o.type = type || 'sine';
    o.frequency.setValueAtTime(freq, t0);
    g.gain.setValueAtTime(0.0001, t0);
    g.gain.exponentialRampToValueAtTime(Math.max(0.001, vol || 0.12), t0 + 0.01);
    g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
    o.connect(g);
    g.connect(c.destination);
    o.start(t0);
    o.stop(t0 + dur + 0.02);
  }

  function noise(dur, vol) {
    const c = ac();
    if (!c || !enabled) return;
    const n = Math.floor(c.sampleRate * dur);
    const buf = c.createBuffer(1, n, c.sampleRate);
    const data = buf.getChannelData(0);
    for (let i = 0; i < n; i++) data[i] = (Math.random() * 2 - 1) * (1 - i / n);
    const src = c.createBufferSource();
    const g = c.createGain();
    src.buffer = buf;
    g.gain.value = vol || 0.08;
    src.connect(g);
    g.connect(c.destination);
    src.start();
  }

  function play(name) {
    if (!enabled) return;
    try {
      switch (name) {
        case 'click': tone(880, 0.06, 'square', 0.06); break;
        case 'fold': tone(220, 0.18, 'triangle', 0.1); break;
        case 'check': tone(520, 0.08, 'sine', 0.08); break;
        case 'call': tone(440, 0.1, 'sine', 0.09); tone(660, 0.1, 'sine', 0.07, (ac()?.currentTime || 0) + 0.08); break;
        case 'raise': tone(600, 0.08, 'square', 0.07); tone(900, 0.12, 'square', 0.06, (ac()?.currentTime || 0) + 0.07); break;
        case 'allin': tone(300, 0.15, 'sawtooth', 0.08); tone(500, 0.2, 'sawtooth', 0.07, (ac()?.currentTime || 0) + 0.1); break;
        case 'deal': noise(0.05, 0.05); break;
        case 'chip': tone(700, 0.05, 'triangle', 0.07); break;
        case 'win': tone(523, 0.12, 'sine', 0.1); tone(659, 0.12, 'sine', 0.09, (ac()?.currentTime || 0) + 0.12); tone(784, 0.18, 'sine', 0.08, (ac()?.currentTime || 0) + 0.24); break;
        case 'your_turn': tone(880, 0.1, 'sine', 0.1); tone(880, 0.1, 'sine', 0.08, (ac()?.currentTime || 0) + 0.16); break;
        case 'join': tone(400, 0.1, 'sine', 0.08); tone(600, 0.12, 'sine', 0.07, (ac()?.currentTime || 0) + 0.1); break;
        case 'chat': tone(1000, 0.05, 'sine', 0.05); break;
        case 'prop_throw': noise(0.08, 0.06); break;
        case 'prop_hit': tone(160, 0.15, 'square', 0.08); break;
        case 'prop_nice': tone(740, 0.1, 'sine', 0.08); tone(990, 0.12, 'sine', 0.07, (ac()?.currentTime || 0) + 0.1); break;
        default: break;
      }
    } catch (_) {}
  }

  function action(act) {
    switch (act) {
      case 'fold': play('fold'); break;
      case 'check': play('check'); break;
      case 'call': play('call'); break;
      case 'raise': play('raise'); break;
      case 'all_in': play('allin'); break;
      case 'blind': play('chip'); break;
      default: break;
    }
  }

  function prop(propId) {
    play('prop_throw');
    setTimeout(() => {
      if (propId === 'flower' || propId === 'clap' || propId === 'beer') play('prop_nice');
      else play('prop_hit');
    }, 350);
  }

  return {
    get enabled() { return enabled; },
    set enabled(v) { enabled = !!v; },
    play,
    click: () => play('click'),
    fold: () => play('fold'),
    check: () => play('check'),
    call: () => play('call'),
    raise: () => play('raise'),
    allIn: () => play('allin'),
    deal: () => play('deal'),
    chip: () => play('chip'),
    win: () => play('win'),
    yourTurn: () => play('your_turn'),
    join: () => play('join'),
    chat: () => play('chat'),
    action,
    prop,
    preload() { ac(); },
    unlock() { ac(); },
  };
})();

window.Sfx = Sfx;
