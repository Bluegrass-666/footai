// voice_capture.js —— 浏览器侧采集与 VAD
//
// 约束（49 号方案 §2、§3；施工设计 §6）：
//   - 只在用户明确开始之后请求麦克风；停止立即释放轨道
//   - 预热帧不上传：确认起始之前的帧只留在本地
//   - 输出单声道 16 kHz、20 毫秒一帧的 pcm_s16le
//   - VAD 只做"像不像语音"的分段判断，不做身份、情绪、环境或内容推断
//   - 不做任何网络请求；不发本地存储
//
// 对外暴露 window.voiceCapture，供 Dart 通过 package:web 调用。

(function () {
  'use strict';

  const TARGET_RATE = 16000;
  const FRAME_MS = 20;
  const SAMPLES_PER_FRAME = (TARGET_RATE * FRAME_MS) / 1000; // 320
  const PREBUFFER_FRAMES = 10; // 200 毫秒

  // vad_profile: v1 —— 安全假设，需按真机数据再调。
  const VAD = {
    profile: 'v1',
    noiseFloorWindowMs: 500,
    startFrames: 3,
    startDbOverFloor: 8,
    uncertainDbOverFloor: 12,
    endCandidateMs: 600,
    sealMs: 1200,
    minAmplitude: 0.003
  };

  const WORKLET_SOURCE = `
class FrameTap extends AudioWorkletProcessor {
  constructor() {
    super();
    this.stopped = false;
    this.port.onmessage = (e) => { if (e.data === 'stop') { this.stopped = true; } };
  }
  process(inputs) {
    if (this.stopped) return false;
    const input = inputs[0];
    if (!input || input.length === 0) return true;
    const channel = input[0];
    if (channel && channel.length) this.port.postMessage(new Float32Array(channel));
    return true;
  }
}
registerProcessor('frame-tap', FrameTap);
`;

  // 采集状态（是否正在接收）与 VAD 判断（像不像语音）是两件事，分开记。
  let capture = 'idle'; // idle | requesting | preparing | capturing | stopped | failed
  let capturing = false; // 起始确认后才为 true
  let stream = null;
  let audioContext = null;
  let workletNode = null;
  let sourceNode = null;
  let callbacks = {};
  let sequence = 0;
  let offsetMs = 0;
  let pending = [];           // 拼接重采样后的样本
  let prebuffer = [];         // 起始确认前的环形缓冲（最多 200 毫秒）
  let deviceSampleRate = 0;
  let stats = null;

  function resetStats() {
    stats = {
      deviceSampleRate: 0,
      framesEmitted: 0,
      framesHeldBeforeStart: 0,
      vadStates: {},
      startedAt: 0
    };
  }
  resetStats();

  function emitState(next) {
    capture = next;
    if (callbacks.onState) {
      try { callbacks.onState(next); } catch (e) { /* 回调异常不影响采集 */ }
    }
  }

  function emitVad(verdict) {
    if (stats) stats.vadStates[verdict] = (stats.vadStates[verdict] || 0) + 1;
    if (callbacks.onVad) {
      try { callbacks.onVad(verdict); } catch (e) { /* 回调异常不影响采集 */ }
    }
  }

  function fail(code, message) {
    capture = 'failed';
    if (callbacks.onError) {
      try { callbacks.onError(code, message); } catch (e) { /* ignore */ }
    }
  }

  function rmsOf(buf) {
    let sum = 0;
    for (let i = 0; i < buf.length; i++) sum += buf[i] * buf[i];
    return Math.sqrt(sum / (buf.length || 1));
  }

  // 线性插值重采样；第一版不追求音质，只保证时间轴正确。
  function resample(input, inRate) {
    if (inRate === TARGET_RATE) return input;
    const ratio = inRate / TARGET_RATE;
    const outLen = Math.floor(input.length / ratio);
    const out = new Float32Array(outLen);
    for (let i = 0; i < outLen; i++) {
      const pos = i * ratio;
      const i0 = Math.floor(pos);
      const i1 = Math.min(i0 + 1, input.length - 1);
      const t = pos - i0;
      out[i] = input[i0] * (1 - t) + input[i1] * t;
    }
    return out;
  }

  function floatToPcm16Base64(samples) {
    const pcm = new Int16Array(samples.length);
    for (let i = 0; i < samples.length; i++) {
      const s = Math.max(-1, Math.min(1, samples[i]));
      pcm[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
    }
    const bytes = new Uint8Array(pcm.buffer);
    let bin = '';
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(bin);
  }

  // VAD 上下文
  let noiseFloor = 0;
  let noiseSamples = [];
  let consecutiveSpeech = 0;
  let silenceRunMs = 0;
  let lastPeak = 0;

  function resetVad() {
    noiseFloor = 0;
    noiseSamples = [];
    consecutiveSpeech = 0;
    silenceRunMs = 0;
    lastPeak = 0;
  }

  function updateNoiseFloor(rms) {
    noiseSamples.push(rms);
    if (noiseSamples.length * FRAME_MS >= VAD.noiseFloorWindowMs) {
      noiseFloor = Math.min.apply(null, noiseSamples);
      noiseSamples = [];
    }
  }

  function thresholdOverFloor(db) {
    const base = Math.max(noiseFloor, VAD.minAmplitude);
    return base * Math.pow(10, db / 20);
  }

  function classify(rms) {
    if (capturing) {
      const endThreshold = thresholdOverFloor(2);
      if (rms < endThreshold) {
        silenceRunMs += FRAME_MS;
        if (silenceRunMs >= VAD.sealMs) return 'seal';
        if (silenceRunMs >= VAD.endCandidateMs) return 'end_candidate';
      } else {
        silenceRunMs = 0;
      }
      return 'speech_active';
    }

    // 起始判定
    if (rms > thresholdOverFloor(VAD.startDbOverFloor)) {
      consecutiveSpeech += 1;
      lastPeak = Math.max(lastPeak, rms);
      if (consecutiveSpeech >= VAD.startFrames) {
        const weak = lastPeak < thresholdOverFloor(VAD.uncertainDbOverFloor);
        return weak ? 'uncertain' : 'speech_active';
      }
      return 'speech_candidate';
    }
    consecutiveSpeech = 0;
    lastPeak = 0;
    return 'silence';
  }

  function emitFrame(samples) {
    const frame = {
      sequence: sequence + 1,
      audioOffsetMs: offsetMs,
      durationMs: FRAME_MS,
      state: capture,
      pcmBase64: floatToPcm16Base64(samples)
    };
    sequence += 1;
    offsetMs += FRAME_MS;
    stats.framesEmitted += 1;
    if (callbacks.onFrame) {
      try { callbacks.onFrame(frame); } catch (e) { /* 回调异常不中断采集 */ }
    }
  }

  function onSamples(samples) {
    const resampled = resample(samples, deviceSampleRate);
    for (let i = 0; i < resampled.length; i++) pending.push(resampled[i]);

    while (pending.length >= SAMPLES_PER_FRAME) {
      const frameSamples = pending.slice(0, SAMPLES_PER_FRAME);
      pending = pending.slice(SAMPLES_PER_FRAME);

      const rms = rmsOf(frameSamples);
      updateNoiseFloor(rms);
      const verdict = classify(rms);

      if (!capturing) {
        prebuffer.push(frameSamples);
        if (prebuffer.length > PREBUFFER_FRAMES) prebuffer.shift();
        stats.framesHeldBeforeStart += 1;
        emitVad(verdict);

        if (verdict === 'speech_active' || verdict === 'uncertain') {
          capturing = true;
          emitState('capturing');
          // 确认起始：先补发前置缓冲，再发当前帧
          const held = prebuffer.slice();
          prebuffer = [];
          for (const s of held) emitFrame(s);
        }
        continue;
      }

      if (verdict === 'seal') {
        emitFrame(frameSamples); // 最后一帧仍属于本回合
        emitVad('end_candidate');
        if (callbacks.onSeal) {
          try { callbacks.onSeal({ sequence: sequence, audioOffsetMs: offsetMs }); } catch (e) { /* ignore */ }
        }
        stop();
        return;
      }

      emitFrame(frameSamples);
      emitVad(verdict);
    }
  }

  async function start(options) {
    callbacks = options || {};
    if (capture === 'capturing' || capture === 'requesting') {
      return false;
    }
    capturing = false;
    resetStats();
    resetVad();
    sequence = 0;
    offsetMs = 0;
    pending = [];
    prebuffer = [];
    emitState('requesting');

    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      fail('unsupported', '当前浏览器不支持麦克风采集');
      return false;
    }

    try {
      stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          channelCount: 1,
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true
        }
      });
    } catch (err) {
      const name = err && err.name ? err.name : 'unknown';
      if (name === 'NotAllowedError' || name === 'SecurityError') {
        fail('permission_denied', '没有麦克风许可，仍可完整使用文字。');
      } else if (name === 'NotFoundError') {
        fail('device_unavailable', '暂时找不到可用麦克风。');
      } else {
        fail('capture_failed', '无法开始采集声音。');
      }
      return false;
    }

    const tracks = stream.getAudioTracks();
    if (!tracks.length) {
      fail('device_unavailable', '暂时找不到可用麦克风。');
      return false;
    }

    audioContext = new (window.AudioContext || window.webkitAudioContext)();
    deviceSampleRate = audioContext.sampleRate;
    stats.deviceSampleRate = deviceSampleRate;
    stats.startedAt = Date.now();

    const blob = new Blob([WORKLET_SOURCE], { type: 'application/javascript' });
    const url = URL.createObjectURL(blob);
    try {
      await audioContext.audioWorklet.addModule(url);
    } finally {
      URL.revokeObjectURL(url);
    }

    sourceNode = audioContext.createMediaStreamSource(stream);
    workletNode = new AudioWorkletNode(audioContext, 'frame-tap');
    workletNode.port.onmessage = (event) => onSamples(event.data);
    sourceNode.connect(workletNode);
    // 不接 destination：本地监听会产生回声

    emitState('preparing');
    console.log('[voice_capture] 设备采样率', deviceSampleRate, '目标 16000');
    return true;
  }

  function stop() {
    if (workletNode) {
      try { workletNode.port.postMessage('stop'); } catch (e) { /* ignore */ }
      try { workletNode.disconnect(); } catch (e) { /* ignore */ }
      workletNode = null;
    }
    if (sourceNode) {
      try { sourceNode.disconnect(); } catch (e) { /* ignore */ }
      sourceNode = null;
    }
    if (audioContext) {
      try { audioContext.close(); } catch (e) { /* ignore */ }
      audioContext = null;
    }
    if (stream) {
      for (const track of stream.getTracks()) {
        try { track.stop(); } catch (e) { /* ignore */ }
      }
      stream = null;
    }
    pending = [];
    prebuffer = [];
    capturing = false;
    if (capture !== 'failed') emitState('stopped');
  }

  window.voiceCapture = {
    start: start,
    stop: stop,
    getState: function () { return capture; },
    getStats: function () { return JSON.parse(JSON.stringify(stats)); },
    getVadProfile: function () { return VAD.profile; },
    // 只供确定性测试使用：直接驱动 VAD 判定，不碰麦克风。
    __test: {
      reset: function () { resetVad(); capturing = false; capture = 'idle'; },
      setFloor: function (value) { noiseFloor = value; },
      setCapturing: function (value) { capturing = value; },
      classify: function (rms) { return classify(rms); },
      thresholds: function () {
        return {
          start: thresholdOverFloor(VAD.startDbOverFloor),
          uncertain: thresholdOverFloor(VAD.uncertainDbOverFloor)
        };
      }
    }
  };
})();
