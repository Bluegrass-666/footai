// voice_capture_vad_test.js —— VAD 五态的确定性验证（不碰麦克风）
//
// 运行：node apps/companion_client/web/voice_capture_vad_test.js
// 退出码：0 = 全部通过；1 = 有失败。

'use strict';

const path = require('path');

global.window = { AudioContext: function () {}, webkitAudioContext: function () {} };
// Node 24 自带 navigator getter，必须用 defineProperty 覆盖。
Object.defineProperty(globalThis, 'navigator', {
  value: { mediaDevices: { getUserMedia: async () => { throw new Error('not used'); } } },
  configurable: true,
  writable: true
});
global.btoa = (s) => Buffer.from(s, 'binary').toString('base64');

require(path.join(__dirname, 'voice_capture.js'));

const vad = global.window.voiceCapture.__test;
const checks = [];
function check(name, ok, detail) {
  checks.push({ name, ok, detail });
  console.log((ok ? '[PASS] ' : '[FAIL] ') + name + (detail ? '  ' + detail : ''));
}

// 噪声底取最小可辨识振幅 0.003；起始阈值 +8 dB，不确定阈值 +12 dB。
vad.reset();
vad.setFloor(0.003);
const t = vad.thresholds();

check('阈值关系符合预期（起始 8 dB < 不确定 12 dB）',
  t.start < t.uncertain,
  `start=${t.start.toFixed(5)} uncertain=${t.uncertain.toFixed(5)}`);

// 1) silence：低于起始阈值
vad.reset();
vad.setFloor(0.003);
check('silence：低能量帧判为静默',
  vad.classify(t.start * 0.8) === 'silence');

// 2) speech_candidate → uncertain：连续 3 帧高于起始但低于不确定阈值
vad.reset();
vad.setFloor(0.003);
const weakRms = (t.start + t.uncertain) / 2;
const v1 = vad.classify(weakRms);
const v2 = vad.classify(weakRms);
const v3 = vad.classify(weakRms);
check('speech_candidate：前两帧只是候选',
  v1 === 'speech_candidate' && v2 === 'speech_candidate',
  `${v1}/${v2}`);
check('uncertain：确认起始但能量接近阈值',
  v3 === 'uncertain', v3);

// 3) speech_active：连续 3 帧明显高于不确定阈值
vad.reset();
vad.setFloor(0.003);
const strongRms = t.uncertain * 2;
vad.classify(strongRms);
vad.classify(strongRms);
check('speech_active：能量明确时确认语音',
  vad.classify(strongRms) === 'speech_active');

// 4) end_candidate：确认后静音超过 600 毫秒（30 帧 / 20 毫秒）
vad.reset();
vad.setFloor(0.003);
vad.setCapturing(true);
let sawEnd = '';
for (let i = 0; i < 30; i++) sawEnd = vad.classify(0.0001);
check('end_candidate：静音 600 毫秒后转为末尾候选',
  sawEnd === 'end_candidate', sawEnd);

// 5) seal：静音持续到 1200 毫秒（60 帧）
let sawSeal = '';
for (let i = 0; i < 31; i++) sawSeal = vad.classify(0.0001);
check('seal：静音持续 1200 毫秒后封口',
  sawSeal === 'seal', sawSeal);

// 6) 有声音时不会误封口
vad.reset();
vad.setFloor(0.003);
vad.setCapturing(true);
check('确认后持续有声音保持 speech_active',
  vad.classify(t.uncertain * 2) === 'speech_active');

const failed = checks.filter((c) => !c.ok);
console.log('');
console.log(`结果：通过 ${checks.length - failed.length} / 失败 ${failed.length}`);
process.exit(failed.length === 0 ? 0 : 1);
