/** 中文语音口播：系统声线 + 手机空列表时的合成档位回退 */
const Voice = (() => {
  let enabled = true;
  let last = '';
  /** @type {SpeechSynthesisVoice|null} */
  let current = null;
  /** @type {object|null} */
  let profile = null;
  /** @type {Array<object>} */
  let cachedProfiles = [];

  const KNOWN = [
    [/ting-?ting|婷婷/i, '婷婷（女声）', 'female'],
    [/mei-?jia|美嘉/i, '美嘉（女声）', 'female'],
    [/sin-?ji|善怡/i, '善怡（女声）', 'female'],
    [/tian-?tian|甜甜/i, '甜甜（女声）', 'female'],
    [/xiao.?xiao|晓晓/i, '晓晓（女声）', 'female'],
    [/xiao.?yi|晓伊/i, '晓伊（女声）', 'female'],
    [/yunxi|云希/i, '云希（男声）', 'male'],
    [/yunyang|云扬/i, '云扬（男声）', 'male'],
    [/yunjian|云健/i, '云健（男声）', 'male'],
    [/kangkang|康康/i, '康康（男声）', 'male'],
    [/female|woman|女/i, null, 'female'],
    [/male|man|男/i, null, 'male'],
  ];

  /** 手机浏览器常拿不到 getVoices，仍保证下拉可选并可朗读 */
  const FALLBACKS = [
    { key: 'zh_f_0', label: '女声1', gender: 'female', pitch: 1.12, rate: 0.95 },
    { key: 'zh_f_1', label: '女声2', gender: 'female', pitch: 1.25, rate: 0.98 },
    { key: 'zh_f_2', label: '女声3（软）', gender: 'female', pitch: 1.18, rate: 0.9 },
    { key: 'zh_m_0', label: '男声1', gender: 'male', pitch: 0.88, rate: 0.95 },
    { key: 'zh_m_1', label: '男声2', gender: 'male', pitch: 0.75, rate: 0.92 },
    { key: 'zh_m_2', label: '男声3（沉）', gender: 'male', pitch: 0.68, rate: 0.9 },
  ];

  function storageKey() { return 'pok_tts_voice_v2'; }
  function loadSaved() {
    try { return JSON.parse(localStorage.getItem(storageKey()) || 'null'); } catch (_) { return null; }
  }
  function saveProfile(p) {
    try {
      localStorage.setItem(storageKey(), JSON.stringify({
        key: p.key, uri: p.uri, gender: p.gender, pitch: p.pitch, rate: p.rate,
      }));
    } catch (_) {}
  }

  function voiceUri(v) {
    if (!v) return '';
    return `${v.voiceURI || v.name}||${v.lang}`;
  }

  function detectGender(v) {
    const s = `${v.name || ''} ${v.voiceURI || ''}`;
    for (const [re, , g] of KNOWN) {
      if (re.test(s) && g) return g;
    }
    return 'unknown';
  }

  function zhLabel(v, index, genderBucketIndex) {
    const s = `${v.name || ''} ${v.voiceURI || ''}`;
    for (const [re, label] of KNOWN) {
      if (label && re.test(s)) return label;
    }
    const g = detectGender(v);
    if (g === 'female') return `女声${genderBucketIndex.f}`;
    if (g === 'male') return `男声${genderBucketIndex.m}`;
    return `中文声线${index + 1}`;
  }

  function listSystemVoices() {
    if (!window.speechSynthesis) return [];
    try {
      return speechSynthesis.getVoices() || [];
    } catch (_) {
      return [];
    }
  }

  function listZhVoices() {
    const all = listSystemVoices();
    const zh = all.filter((v) =>
      /zh|cmn|yue/i.test(v.lang || '')
      || /chinese|中国|香港|台湾|粤|晓|云|婷|美嘉/i.test(v.name || ''));
    return (zh.length ? zh : all).slice().sort((a, b) => {
      const as = (/zh[-_]?CN/i.test(a.lang) ? 0 : 1);
      const bs = (/zh[-_]?CN/i.test(b.lang) ? 0 : 1);
      if (as !== bs) return as - bs;
      return (a.name || '').localeCompare(b.name || '', 'zh');
    });
  }

  function buildFallbackProfiles() {
    return FALLBACKS.map((f) => ({
      voice: null,
      uri: `fallback||${f.key}`,
      key: f.key,
      gender: f.gender,
      label: f.label,
      name: f.label,
      locale: 'zh-CN',
      id: f.key,
      pitch: f.pitch,
      rate: f.rate,
      fallback: true,
    }));
  }

  function buildProfiles() {
    const list = listZhVoices();
    if (!list.length) {
      cachedProfiles = buildFallbackProfiles();
      return cachedProfiles;
    }
    const counters = { f: 0, m: 0, u: 0 };
    const sys = list.map((v, i) => {
      const gender = detectGender(v);
      let n;
      if (gender === 'female') { counters.f += 1; n = { f: counters.f, m: counters.m }; }
      else if (gender === 'male') { counters.m += 1; n = { f: counters.f, m: counters.m }; }
      else { counters.u += 1; n = { f: counters.f, m: counters.m }; }
      const key = gender === 'female'
        ? `zh_f_${counters.f - 1}`
        : gender === 'male'
          ? `zh_m_${counters.m - 1}`
          : `zh_u_${counters.u - 1}`;
      return {
        voice: v,
        uri: voiceUri(v),
        key,
        gender,
        label: zhLabel(v, i, n),
        name: v.name,
        locale: v.lang || 'zh-CN',
        id: v.voiceURI || '',
        pitch: gender === 'male' ? 0.9 : 1.08,
        rate: 0.95,
        fallback: false,
      };
    });
    // 系统音色很少时补合成档，保证至少有几项可选
    cachedProfiles = sys.length >= 2 ? sys : sys.concat(buildFallbackProfiles());
    return cachedProfiles;
  }

  function applySavedOrDefault() {
    const profiles = buildProfiles();
    if (!profiles.length) {
      current = null;
      profile = null;
      return;
    }
    const saved = loadSaved();
    let hit = null;
    if (saved) {
      hit = profiles.find((p) => p.key === saved.key || p.uri === saved.uri) || null;
    }
    if (!hit) {
      hit = profiles.find((p) => /婷婷|美嘉|晓晓|女声1/.test(p.label))
        || profiles.find((p) => p.gender === 'female')
        || profiles[0];
    }
    current = hit.voice;
    profile = {
      key: hit.key,
      name: hit.name,
      locale: hit.locale,
      id: hit.id,
      gender: hit.gender,
      pitch: hit.pitch,
      rate: hit.rate,
      uri: hit.uri,
    };
    saveProfile(hit);
  }

  function getVoicesForUi() {
    const profiles = buildProfiles();
    const curKey = profile && profile.key;
    const curUri = profile && profile.uri;
    return profiles.map((p) => ({
      uri: p.uri,
      key: p.key,
      name: p.name,
      lang: p.locale,
      gender: p.gender,
      label: p.label,
      selected: !!(curKey && p.key === curKey) || !!(curUri && p.uri === curUri),
    }));
  }

  function setVoiceByUri(uri) {
    const hit = buildProfiles().find((p) => p.uri === uri || p.key === uri);
    if (!hit) return false;
    current = hit.voice;
    profile = {
      key: hit.key, name: hit.name, locale: hit.locale, id: hit.id,
      gender: hit.gender, pitch: hit.pitch, rate: hit.rate, uri: hit.uri,
    };
    saveProfile(hit);
    return true;
  }

  function cycleNext() {
    const list = getVoicesForUi();
    if (!list.length) return null;
    const idx = list.findIndex((v) => v.selected);
    const next = list[(idx + 1) % list.length];
    setVoiceByUri(next.uri);
    return next;
  }

  function getChatVoice() {
    if (!profile) applySavedOrDefault();
    if (!profile) return undefined;
    return {
      key: profile.key,
      name: profile.name,
      locale: profile.locale || 'zh-CN',
      id: profile.id,
      gender: profile.gender,
    };
  }

  function resolveProfile(meta) {
    const profiles = buildProfiles();
    if (!profiles.length) return null;
    if (!meta) return profiles.find((p) => profile && p.key === profile.key) || profiles[0];
    if (meta.key) {
      const byKey = profiles.find((p) => p.key === meta.key);
      if (byKey) return byKey;
    }
    if (meta.id) {
      const byId = profiles.find((p) => p.id === meta.id || (p.uri && p.uri.includes(meta.id)));
      if (byId) return byId;
    }
    if (meta.name) {
      const byName = profiles.find((p) => p.name === meta.name || p.label === meta.name);
      if (byName) return byName;
    }
    if (meta.gender === 'female' || meta.gender === 'male') {
      const byG = profiles.find((p) => p.gender === meta.gender);
      if (byG) return byG;
    }
    return profiles.find((p) => profile && p.key === profile.key) || profiles[0];
  }

  function unlock() {
    if (!window.speechSynthesis) return;
    try {
      // 部分手机必须先 speak 空/短句才开放声线列表
      speechSynthesis.cancel();
      const u = new SpeechSynthesisUtterance(' ');
      u.lang = 'zh-CN';
      u.volume = 0;
      speechSynthesis.speak(u);
      speechSynthesis.cancel();
    } catch (_) {}
  }

  function speak(text, force, opts) {
    if (!enabled || !text) return;
    if (!window.speechSynthesis) {
      try { console.warn('speechSynthesis unavailable'); } catch (_) {}
      return;
    }
    if (!force && last === text) return;
    last = text;
    try {
      if (!profile) applySavedOrDefault();
      // 再刷一次，避免 iOS 首次仍为空
      if (!listSystemVoices().length) {
        try { speechSynthesis.getVoices(); } catch (_) {}
      }
      speechSynthesis.cancel();
      const u = new SpeechSynthesisUtterance(text);
      const p = (opts && opts.profile) || null;
      const v = (opts && opts.voice) || (p && p.voice) || current;
      u.lang = (v && v.lang) || (p && p.locale) || (opts && opts.locale) || 'zh-CN';
      u.rate = (opts && opts.rate) || (p && p.rate) || (profile && profile.rate) || 0.95;
      u.pitch = (opts && opts.pitch) || (p && p.pitch) || (profile && profile.pitch) || 1.05;
      u.volume = 1;
      if (v) u.voice = v;
      speechSynthesis.speak(u);
    } catch (_) {}
  }

  function speakAs(text, meta) {
    const p = resolveProfile(meta);
    speak(text, true, { profile: p, voice: p && p.voice, locale: meta && meta.locale });
  }

  function speakAllIn(who) {
    const text = who ? `${who}，ALL IN！` : 'ALL IN！';
    speak(text, true, { rate: 1.05, pitch: 1.35 });
  }

  function action(a, name) {
    const who = name || '';
    switch (a) {
      case 'fold': speak(who ? `${who}，弃牌` : '弃牌'); break;
      case 'check': speak(who ? `${who}，过牌` : '过牌'); break;
      case 'call': speak(who ? `${who}，跟注` : '跟注'); break;
      case 'raise': speak(who ? `${who}，加注` : '加注'); break;
      case 'all_in': speakAllIn(who); break;
      default: break;
    }
  }

  function preview() {
    unlock();
    speak('轮到你了。跟注。加注。', true);
  }

  function refreshVoices() {
    buildProfiles();
    applySavedOrDefault();
  }

  function boot() {
    cachedProfiles = buildFallbackProfiles();
    applySavedOrDefault();
    if (!window.speechSynthesis) {
      return;
    }
    refreshVoices();
    const onVoices = () => {
      refreshVoices();
      try {
        if (typeof window.__pokOnVoicesReady === 'function') window.__pokOnVoicesReady();
      } catch (_) {}
    };
    try { speechSynthesis.onvoiceschanged = onVoices; } catch (_) {}
    // iOS / Android WebView 常延迟填充
    [0, 200, 600, 1500, 3000, 6000].forEach((ms) => setTimeout(onVoices, ms));
    // 首次用户点击时解锁（挂到 document，避免漏绑）
    const once = () => {
      unlock();
      onVoices();
      document.removeEventListener('touchstart', once, true);
      document.removeEventListener('click', once, true);
    };
    document.addEventListener('touchstart', once, true);
    document.addEventListener('click', once, true);
  }

  boot();

  return {
    get enabled() { return enabled; },
    set enabled(v) { enabled = !!v; },
    get currentLabel() {
      const ui = getVoicesForUi().find((v) => v.selected);
      return ui ? ui.label : '女声1';
    },
    getVoicesForUi,
    setVoiceByUri,
    cycleNext,
    getChatVoice,
    speakAs,
    preview,
    unlock,
    refreshVoices,
    speak,
    action,
    yourTurn: () => speak('轮到你了', true),
    win: (name) => speak(`${name}，获胜`, true),
    prop: (from, label) => speak(`${from} 丢出${label}`, true),
    startGame: () => speak('游戏开始', true),
    pleaseReady: () => speak('请准备', true),
  };
})();

window.Voice = Voice;
