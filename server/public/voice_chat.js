/** 房间语音开麦：完整分片经 WebSocket 转发；与口播可同时播放（口播时开麦声压低） */
const VoiceChat = (() => {
  let micOn = false;
  let mediaStream = null;
  let recorder = null;
  let sendFn = null;
  let chunkTimer = null;
  let flushBusy = false;
  /** 闭麦时若 flush 正忙，结束后再补一次 final flush */
  let pendingStop = false;
  let mixCount = 0;
  const VOL_NORMAL = 1.0;
  const VOL_WITH_TTS = 1.0;
  /** @type {Set<number>} */
  const speaking = new Set();
  let audioEl = null;
  let playBusy = false;
  let playPrimed = false;
  let jitterTimer = null;
  /** @type {Array<{data:string,mime:string}>} */
  const playQ = [];

  /** 分片时长（不含尾音垫） */
  const CHUNK_MS = 1200;
  /** 切段/闭麦前多录一段，避免末字被编码器 stop 吃掉 */
  const TRAIL_MS = 320;
  const BITRATE = 48000;
  const MIN_BYTES = 400;
  const MAX_BYTES = 120000;
  const PLAY_TIMEOUT_MS = 2800;
  const JITTER_CHUNKS = 2;
  const JITTER_WAIT_MS = 380;

  function setSender(fn) { sendFn = fn; }
  function isOn() { return micOn; }
  function speakingSeats() { return [...speaking]; }
  function currentVol() { return mixCount > 0 ? VOL_WITH_TTS : VOL_NORMAL; }
  function isMixing() { return mixCount > 0; }
  function hasIncoming() { return playBusy || playQ.length > 0; }

  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  function onMicState(seat, on) {
    if (seat == null || seat < 0) return;
    if (on) speaking.add(seat);
    else speaking.delete(seat);
  }

  function syncSpeaking(seats) {
    speaking.clear();
    (seats || []).forEach((s) => {
      if (s && s.micOn) speaking.add(s.seat);
    });
  }

  function pickMime() {
    const types = [
      'audio/webm;codecs=opus',
      'audio/webm',
      'audio/ogg;codecs=opus',
      'audio/mp4',
    ];
    for (const t of types) {
      if (window.MediaRecorder && MediaRecorder.isTypeSupported(t)) return t;
    }
    return '';
  }

  function startRecorder() {
    if (!mediaStream || !micOn) return;
    const mime = pickMime();
    recorder = mime
      ? new MediaRecorder(mediaStream, {
        mimeType: mime,
        audioBitsPerSecond: BITRATE,
      })
      : new MediaRecorder(mediaStream);
    const useMime = recorder.mimeType || mime || 'audio/webm';
    recorder.ondataavailable = async (ev) => {
      if (!ev.data || !ev.data.size || !sendFn) return;
      if (ev.data.size < MIN_BYTES || ev.data.size > MAX_BYTES) return;
      try {
        const buf = await ev.data.arrayBuffer();
        const bytes = new Uint8Array(buf);
        let bin = '';
        for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
        sendFn({ type: 'voice_chunk', data: btoa(bin), mime: useMime });
      } catch (_) {}
    };
    recorder.start();
  }

  function armChunkTimer() {
    if (chunkTimer) {
      clearTimeout(chunkTimer);
      chunkTimer = null;
    }
    if (!micOn) return;
    chunkTimer = setTimeout(() => { flushChunk(false); }, CHUNK_MS);
  }

  /** 口播开始：开麦音量保持偏大，标记混音中 */
  function duckPlayback() {
    mixCount += 1;
    try { if (audioEl) audioEl.volume = VOL_WITH_TTS; } catch (_) {}
  }

  function unduckPlayback() {
    mixCount = Math.max(0, mixCount - 1);
    try { if (audioEl) audioEl.volume = currentVol(); } catch (_) {}
  }

  function holdPlayback() { duckPlayback(); }
  function releasePlayback() { unduckPlayback(); }
  function holdCapture() {}
  function releaseCapture() {}

  /**
   * @param {boolean} finalChunk 闭麦时 true：录完尾音发送最后一片，不再重启
   */
  async function flushChunk(finalChunk) {
    if (flushBusy) {
      if (finalChunk) pendingStop = true;
      return;
    }
    if (!recorder) return;
    if (!finalChunk && !micOn) return;
    if (recorder.state !== 'recording') return;
    flushBusy = true;
    if (chunkTimer) {
      clearTimeout(chunkTimer);
      chunkTimer = null;
    }
    try {
      // 尾音垫：切段前再录一小段
      await sleep(TRAIL_MS);
      if (!finalChunk && !micOn) return;
      if (!recorder || recorder.state !== 'recording') return;

      // 尽量把编码器缓冲刷出来
      try {
        if (typeof recorder.requestData === 'function') recorder.requestData();
      } catch (_) {}
      await sleep(40);

      const rec = recorder;
      const done = new Promise((resolve) => {
        const prev = rec.onstop;
        rec.onstop = () => {
          try { if (typeof prev === 'function') prev(); } catch (_) {}
          resolve();
        };
      });
      rec.stop();
      await done;

      // 尽快开下一段；若已请求闭麦则本片即为尾片
      if (!finalChunk && micOn && !pendingStop) {
        startRecorder();
        armChunkTimer();
      }
    } catch (_) {
      if (!finalChunk && micOn && !pendingStop) {
        try {
          startRecorder();
          armChunkTimer();
        } catch (__) {}
      }
    } finally {
      flushBusy = false;
      if (pendingStop) {
        pendingStop = false;
        if (recorder && recorder.state === 'recording') {
          await flushChunk(true);
        }
      }
    }
  }

  async function start() {
    if (micOn) return true;
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      throw new Error('当前浏览器不支持麦克风');
    }
    mediaStream = await navigator.mediaDevices.getUserMedia({
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        channelCount: 1,
      },
      video: false,
    });
    micOn = true;
    startRecorder();
    armChunkTimer();
    sendFn && sendFn({ type: 'mic', on: true });
    return true;
  }

  async function stop() {
    if (chunkTimer) {
      clearTimeout(chunkTimer);
      chunkTimer = null;
    }
    if (micOn) {
      if (flushBusy) {
        pendingStop = true;
        while (flushBusy || pendingStop) {
          await sleep(40);
        }
      } else if (recorder && recorder.state === 'recording') {
        try {
          await flushChunk(true);
        } catch (_) {}
      }
    }
    micOn = false;
    try {
      if (recorder && recorder.state !== 'inactive') recorder.stop();
    } catch (_) {}
    recorder = null;
    if (mediaStream) {
      mediaStream.getTracks().forEach((t) => t.stop());
      mediaStream = null;
    }
    sendFn && sendFn({ type: 'mic', on: false });
  }

  async function toggle() {
    if (micOn) {
      await stop();
      return false;
    }
    await start();
    return true;
  }

  function kickPlay() {
    if (playBusy || !playQ.length) return;
    if (playPrimed || playQ.length >= JITTER_CHUNKS) {
      if (jitterTimer) {
        clearTimeout(jitterTimer);
        jitterTimer = null;
      }
      drainPlay();
      return;
    }
    if (jitterTimer) return;
    jitterTimer = setTimeout(() => {
      jitterTimer = null;
      if (!playBusy && playQ.length) drainPlay();
    }, JITTER_WAIT_MS);
  }

  function playChunk(data, mime) {
    if (!data) return;
    playQ.push({ data, mime: mime || 'audio/webm' });
    if (playQ.length > 10) playQ.splice(0, playQ.length - 10);
    kickPlay();
  }

  function waitEnded(el, maxMs) {
    return new Promise((resolve) => {
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        el.removeEventListener('ended', finish);
        el.removeEventListener('error', finish);
        resolve();
      };
      el.addEventListener('ended', finish);
      el.addEventListener('error', finish);
      setTimeout(finish, maxMs);
    });
  }

  async function drainPlay() {
    if (playBusy) return;
    playBusy = true;
    playPrimed = true;
    try {
      while (playQ.length) {
        const item = playQ.shift();
        try {
          const bin = atob(item.data);
          if (bin.length < MIN_BYTES) continue;
          const bytes = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
          const blob = new Blob([bytes], { type: item.mime });
          const url = URL.createObjectURL(blob);
          if (!audioEl) audioEl = new Audio();
          audioEl.src = url;
          audioEl.volume = currentVol();
          await audioEl.play().catch(() => {});
          await waitEnded(audioEl, PLAY_TIMEOUT_MS);
          setTimeout(() => URL.revokeObjectURL(url), 4000);
        } catch (_) {}
      }
    } finally {
      playBusy = false;
      if (!playQ.length) playPrimed = false;
      else drainPlay();
    }
  }

  return {
    setSender, isOn, toggle, start, stop, playChunk,
    onMicState, speakingSeats, syncSpeaking,
    duckPlayback, unduckPlayback, isMixing, hasIncoming,
    holdPlayback, releasePlayback, holdCapture, releaseCapture,
  };
})();

window.VoiceChat = VoiceChat;
