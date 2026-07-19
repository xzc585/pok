/** 房间语音开麦：MediaRecorder 分片经 WebSocket 转发（降噪/静音门控） */
const VoiceChat = (() => {
  let micOn = false;
  let mediaStream = null;
  let recorder = null;
  let sendFn = null;
  /** @type {Set<number>} */
  const speaking = new Set();
  let audioEl = null;
  let playBusy = false;
  /** @type {Array<{data:string,mime:string}>} */
  const playQ = [];

  function setSender(fn) { sendFn = fn; }
  function isOn() { return micOn; }
  function speakingSeats() { return [...speaking]; }

  function onMicState(seat, on) {
    if (on) speaking.add(seat);
    else speaking.delete(seat);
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

  function roughEnergy(bytes) {
    if (!bytes || bytes.length < 64) return 0;
    const start = Math.min((bytes.length / 3) | 0, bytes.length - 32);
    let sum = 0;
    let sum2 = 0;
    let n = 0;
    for (let i = start; i < bytes.length; i += 3) {
      const v = bytes[i];
      sum += v;
      sum2 += v * v;
      n += 1;
    }
    if (n < 8) return 0;
    const mean = sum / n;
    return sum2 / n - mean * mean;
  }

  async function start() {
    if (micOn) return true;
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      throw new Error('当前浏览器不支持麦克风');
    }
    const mime = pickMime();
    mediaStream = await navigator.mediaDevices.getUserMedia({
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        channelCount: 1,
      },
      video: false,
    });
    recorder = mime
      ? new MediaRecorder(mediaStream, {
        mimeType: mime,
        audioBitsPerSecond: 12000,
      })
      : new MediaRecorder(mediaStream);
    const useMime = recorder.mimeType || mime || 'audio/webm';
    recorder.ondataavailable = async (ev) => {
      if (!micOn || !ev.data || !ev.data.size || !sendFn) return;
      // 过小≈静音，过大跳过
      if (ev.data.size < 700 || ev.data.size > 28000) return;
      try {
        const buf = await ev.data.arrayBuffer();
        const bytes = new Uint8Array(buf);
        if (roughEnergy(bytes) < 160) return;
        let bin = '';
        for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
        sendFn({ type: 'voice_chunk', data: btoa(bin), mime: useMime });
      } catch (_) {}
    };
    // 稍长分片，减少切段噪声
    recorder.start(520);
    micOn = true;
    sendFn && sendFn({ type: 'mic', on: true });
    return true;
  }

  async function stop() {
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

  function playChunk(data, mime) {
    if (!data) return;
    playQ.push({ data, mime: mime || 'audio/webm' });
    if (playQ.length > 4) playQ.splice(0, playQ.length - 4);
    if (!playBusy) drainPlay();
  }

  async function drainPlay() {
    if (playBusy) return;
    playBusy = true;
    try {
      while (playQ.length) {
        const item = playQ.shift();
        try {
          const bin = atob(item.data);
          if (bin.length < 400) continue;
          const bytes = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
          const blob = new Blob([bytes], { type: item.mime });
          const url = URL.createObjectURL(blob);
          if (!audioEl) audioEl = new Audio();
          try { audioEl.pause(); } catch (_) {}
          audioEl.src = url;
          audioEl.volume = 0.9;
          await audioEl.play().catch(() => {});
          await new Promise((r) => setTimeout(r, 400));
          setTimeout(() => URL.revokeObjectURL(url), 6000);
        } catch (_) {}
      }
    } finally {
      playBusy = false;
    }
  }

  return {
    setSender, isOn, toggle, start, stop, playChunk, onMicState, speakingSeats,
  };
})();

window.VoiceChat = VoiceChat;
