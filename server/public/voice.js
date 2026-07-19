/** 中文语音口播：系统 TTS 优先，失败则用云端音频（兼容小米/华为/QQ 等国产浏览器） */
const Voice = (() => {
  let enabled = true;
  let last = '';
  /** @type {SpeechSynthesisVoice|null} */
  let current = null;
  /** @type {object|null} */
  let profile = null;
  /** @type {Array<object>} */
  let cachedProfiles = [];
  /** @type {'auto'|'native'|'cloud'} */
  let engine = 'auto';
  let audioEl = null;
  let audioUnlocked = false;
  /** @type {Promise<void>} */
  let playChain = Promise.resolve();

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
    { key: 'zh_f_0', label: '女声1', gender: 'female', pitch: 1.12, rate: 0.95, per: 0 },
    { key: 'zh_f_1', label: '女声2', gender: 'female', pitch: 1.25, rate: 0.98, per: 4 },
    { key: 'zh_f_2', label: '女声3（软）', gender: 'female', pitch: 1.18, rate: 0.9, per: 0 },
    { key: 'zh_m_0', label: '男声1', gender: 'male', pitch: 0.88, rate: 0.95, per: 1 },
    { key: 'zh_m_1', label: '男声2', gender: 'male', pitch: 0.75, rate: 0.92, per: 3 },
    { key: 'zh_m_2', label: '男声3（沉）', gender: 'male', pitch: 0.68, rate: 0.9, per: 1 },
  ];

  function hasNativeTts() {
    try {
      return !!(window.speechSynthesis && typeof SpeechSynthesisUtterance !== 'undefined');
    } catch (_) {
      return false;
    }
  }

  function storageKey() { return 'pok_tts_voice_v2'; }
  function loadSaved() {
    try { return JSON.parse(localStorage.getItem(storageKey()) || 'null'); } catch (_) { return null; }
  }
  function saveProfile(p) {
    try {
      localStorage.setItem(storageKey(), JSON.stringify({
        key: p.key, uri: p.uri, gender: p.gender, pitch: p.pitch, rate: p.rate, per: p.per,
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
    if (!hasNativeTts()) return [];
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
      per: f.per,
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
      const fb = FALLBACKS.find((x) => x.key === key) || FALLBACKS[0];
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
        per: fb.per,
        fallback: false,
      };
    });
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
      per: hit.per != null ? hit.per : 0,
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
      per: hit.per != null ? hit.per : 0,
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

  function ensureAudio() {
    if (!audioEl) {
      audioEl = new Audio();
      audioEl.preload = 'auto';
      audioEl.setAttribute('playsinline', 'true');
      audioEl.setAttribute('webkit-playsinline', 'true');
    }
    return audioEl;
  }

  function unlock() {
    // 解锁系统 TTS
    if (hasNativeTts()) {
      try {
        speechSynthesis.cancel();
        const u = new SpeechSynthesisUtterance(' ');
        u.lang = 'zh-CN';
        u.volume = 0;
        speechSynthesis.speak(u);
        speechSynthesis.cancel();
      } catch (_) {}
    }
    // 解锁 HTMLAudio（国产浏览器播云端 TTS 必需）
    try {
      const a = ensureAudio();
      a.muted = true;
      a.src = 'data:audio/wav;base64,UklGRiQAAABXQVZFZm10IBAAAAABAAEAESsAACJWAAACABAAZGF0YQAAAAA=';
      const p = a.play();
      if (p && typeof p.then === 'function') {
        p.then(() => {
          a.pause();
          a.muted = false;
          audioUnlocked = true;
        }).catch(() => {
          a.muted = false;
        });
      } else {
        a.muted = false;
        audioUnlocked = true;
      }
    } catch (_) {}
  }

  function spdFromRate(rate) {
    const r = Number(rate) || 0.95;
    // 百度 spd 0-15，常用 3-7
    return Math.max(1, Math.min(9, Math.round(3 + (1.2 - r) * 8)));
  }

  function ttsHostBase() {
    // 与牌局同一服务器，避免跨域/热链拦截
    try {
      if (location.protocol.startsWith('http') && location.hostname && location.hostname !== 'localhost') {
        return `${location.protocol}//${location.host}`;
      }
    } catch (_) {}
    return 'http://81.69.249.166:8080';
  }

  function cloudUrls(text, per, rate) {
    const t = String(text || '').slice(0, 80);
    const q = encodeURIComponent(t);
    const spd = spdFromRate(rate);
    const speaker = per == null ? 0 : per;
    const base = ttsHostBase();
    return [
      // 自家服务器中转（小米/华为/QQ 最稳）
      `${base}/tts?text=${q}&per=${speaker}&spd=${spd}`,
      // 直连兜底
      `https://tts.baidu.com/text2audio?lan=zh&ie=UTF-8&spd=${spd}&per=${speaker}&source=web&text=${q}`,
      `https://dict.youdao.com/dictvoice?audio=${q}&le=zh`,
    ];
  }

  function mixTtsVolume() {
    const vc = window.VoiceChat;
    // 开麦中 / 有人说话 / 正在收听开麦 → 口播压小，开麦更大声
    const busy = !!(vc?.isOn?.()
      || vc?.isMixing?.()
      || vc?.hasIncoming?.()
      || ((vc?.speakingSeats?.() || []).length > 0));
    return busy ? 0.38 : 1;
  }

  function playUrl(url, vol) {
    return new Promise((resolve, reject) => {
      const a = ensureAudio();
      let done = false;
      const finish = (ok) => {
        if (done) return;
        done = true;
        a.onended = null;
        a.onerror = null;
        a.oncanplaythrough = null;
        if (ok) resolve();
        else reject(new Error('audio fail'));
      };
      try { a.pause(); } catch (_) {}
      a.muted = false;
      a.volume = typeof vol === 'number' ? vol : 1;
      a.src = url;
      a.onended = () => finish(true);
      a.onerror = () => finish(false);
      const p = a.play();
      if (p && typeof p.then === 'function') {
        p.then(() => {
          audioUnlocked = true;
        }).catch(() => finish(false));
      }
      // 过短句兜底
      setTimeout(() => {
        if (!done && a.readyState >= 2 && !a.paused) {
          /* still playing */
        } else if (!done && a.ended) finish(true);
      }, 80);
      setTimeout(() => {
        if (!done) finish(a.currentTime > 0 || !a.paused);
      }, 8000);
    });
  }

  async function speakCloud(text, opts) {
    const p = (opts && opts.profile) || profile;
    const per = (opts && opts.per != null)
      ? opts.per
      : (p && p.per != null ? p.per : ((p && p.gender === 'male') ? 1 : 0));
    const rate = (opts && opts.rate) || (p && p.rate) || 0.95;
    const vol = (opts && typeof opts.volume === 'number') ? opts.volume : mixTtsVolume();
    const urls = cloudUrls(text, per, rate);
    let lastErr = null;
    for (const url of urls) {
      try {
        await playUrl(url, vol);
        engine = 'cloud';
        return true;
      } catch (e) {
        lastErr = e;
      }
    }
    try { console.warn('cloud tts failed', lastErr); } catch (_) {}
    return false;
  }

  function speakNative(text, opts) {
    return new Promise((resolve) => {
      if (!hasNativeTts()) {
        resolve(false);
        return;
      }
      try {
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
        u.volume = (opts && typeof opts.volume === 'number') ? opts.volume : mixTtsVolume();
        if (v) u.voice = v;
        let started = false;
        let settled = false;
        const done = (ok) => {
          if (settled) return;
          settled = true;
          resolve(ok);
        };
        u.onstart = () => { started = true; };
        u.onend = () => { engine = 'native'; done(true); };
        u.onerror = () => done(false);
        speechSynthesis.speak(u);
        // 国产壳浏览器常“假支持”：有 API 但不发声
        setTimeout(() => {
          if (!started) {
            try { speechSynthesis.cancel(); } catch (_) {}
            done(false);
          }
        }, 900);
      } catch (_) {
        resolve(false);
      }
    });
  }

  function speak(text, force, opts) {
    if (!enabled || !text) return;
    if (!force && last === text) return;
    last = text;
    if (!profile) applySavedOrDefault();

    playChain = playChain.then(async () => {
      const vc = window.VoiceChat;
      const nextOpts = Object.assign({}, opts || {}, { volume: mixTtsVolume() });
      try {
        // 标记混音：开麦保持大音量，口播用较小 volume
        if (typeof vc?.duckPlayback === 'function') vc.duckPlayback();
        else if (typeof vc?.holdPlayback === 'function') vc.holdPlayback();
        nextOpts.volume = mixTtsVolume();
        if (engine === 'cloud' || !hasNativeTts()) {
          await speakCloud(text, nextOpts);
          return;
        }
        const ok = await speakNative(text, nextOpts);
        if (!ok) {
          engine = 'cloud';
          await speakCloud(text, nextOpts);
        }
      } finally {
        if (typeof vc?.unduckPlayback === 'function') vc.unduckPlayback();
        else if (typeof vc?.releasePlayback === 'function') vc.releasePlayback();
      }
    }).catch(() => {});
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

  function supportHint() {
    if (hasNativeTts() && engine !== 'cloud') {
      return '可用系统播报；若无声会自动改用网络语音';
    }
    return '当前浏览器用网络语音播报（小米/华为/QQ 等可用）';
  }

  function boot() {
    cachedProfiles = buildFallbackProfiles();
    applySavedOrDefault();
    if (!hasNativeTts()) engine = 'cloud';
    else refreshVoices();
    const onVoices = () => {
      refreshVoices();
      try {
        if (typeof window.__pokOnVoicesReady === 'function') window.__pokOnVoicesReady();
      } catch (_) {}
    };
    if (hasNativeTts()) {
      try { speechSynthesis.onvoiceschanged = onVoices; } catch (_) {}
      [0, 200, 600, 1500, 3000, 6000].forEach((ms) => setTimeout(onVoices, ms));
    } else {
      setTimeout(onVoices, 0);
    }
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
    get engine() { return engine; },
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
    supportHint,
    hasNativeTts,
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
