/** 音效（资源来自 App assets/sounds） */
const Sfx = (() => {
  let enabled = true;
  const cache = {};

  function src(name) {
    return `./sounds/${name}.wav`;
  }

  function play(name) {
    if (!enabled) return;
    try {
      let a = cache[name];
      if (!a) {
        a = new Audio(src(name));
        a.preload = 'auto';
        cache[name] = a;
      }
      // 克隆以便重叠播放
      const p = a.cloneNode();
      p.volume = 0.85;
      p.play().catch(() => {});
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
      if (propId === 'flower' || propId === 'clap' || propId === 'beer') {
        play('prop_nice');
      } else {
        play('prop_hit');
      }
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
    preload() {
      [
        'click', 'fold', 'check', 'call', 'raise', 'allin', 'deal', 'chip',
        'win', 'your_turn', 'join', 'chat', 'prop_throw', 'prop_hit', 'prop_nice',
      ].forEach((n) => {
        try {
          const a = new Audio(src(n));
          a.preload = 'auto';
          cache[n] = a;
        } catch (_) {}
      });
    },
  };
})();

window.Sfx = Sfx;
