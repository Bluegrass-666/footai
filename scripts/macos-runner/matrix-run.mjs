// macOS 矩阵驱动：第 1–5、7、8 步用 CDP 自动断言；第 6 步（键盘焦点环）必须人工。
// 用法：node matrix-run.mjs <浏览器可执行路径> <调试端口> <会话ID> <标签>
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const [browserPath, portArg, sid, label] = process.argv.slice(2);
if (!browserPath || !portArg || !sid) {
  console.error('用法: node matrix-run.mjs <browser> <port> <sessionId> [label]');
  process.exit(2);
}
const port = Number(portArg);
const base = `http://127.0.0.1:${port}`;
const profile = mkdtempSync(join(tmpdir(), 'matrix-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const proc = spawn(browserPath, [
  '--headless=new', '--disable-gpu', '--no-first-run',
  '--window-size=1280,745',
  `--remote-debugging-port=${port}`, '--remote-allow-origins=*',
  '--use-fake-ui-for-media-stream',
  `--user-data-dir=${profile}`,
  `http://127.0.0.1:5173/?session=${sid}`,
], { stdio: 'ignore' });

async function targetWs() {
  for (let i = 0; i < 100; i++) {
    try {
      const list = await (await fetch(base + '/json/list')).json();
      const t = list.find((x) => x.type === 'page' && x.url.includes('127.0.0.1:5173'));
      if (t) return t.webSocketDebuggerUrl;
    } catch {}
    await sleep(300);
  }
  throw new Error('找不到页面目标');
}
const ws = new WebSocket(await targetWs());
let id = 0; const pending = new Map();
ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } };
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
const send = (m, p = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method: m, params: p })); });
const ev = async (x) => (await send('Runtime.evaluate', { expression: x, returnByValue: true, awaitPromise: true })).result?.result?.value;

const results = [];
const rec = (step, ok, detail) => results.push({ step, ok, detail });

for (let i = 0; i < 100; i++) {
  const n = await ev("document.querySelectorAll('flt-semantics[role=button]').length");
  if (n > 5) break;
  await sleep(300);
}
await sleep(800);

async function btnRect(prefix) {
  return await ev(`(() => {
    for (const e of document.querySelectorAll('flt-semantics[role=button]')) {
      const t = (e.textContent || '').trim();
      if (t.startsWith(${JSON.stringify(prefix)})) { const r = e.getBoundingClientRect(); return { x: r.x + r.width/2, y: r.y + r.height/2, top: r.y, bottom: r.y + r.height }; }
    }
    return null;
  })()`);
}
async function tap(prefix) {
  const b = await btnRect(prefix);
  if (!b) return false;
  await send('Input.synthesizeTapGesture', { x: b.x, y: b.y, duration: 80, tapCount: 1 });
  await sleep(700);
  return true;
}
async function sessionJson() {
  return await ev(`(async () => {
    const r = await fetch('http://127.0.0.1:8080/v1/watch-sessions/${sid}', { headers: { 'X-Watch-Session': '${sid}' } });
    return await r.text();
  })()`);
}
async function groupText(label2) {
  return await ev(`(() => {
    const g = [...document.querySelectorAll('flt-semantics[role=group]')].find(e => (e.getAttribute('aria-label') || '').includes(${JSON.stringify(label2)}));
    return g ? (g.textContent || '').trim().slice(0, 200) : null;
  })()`);
}
const vp = JSON.parse(await ev('JSON.stringify({w: window.innerWidth, h: window.innerHeight})'));

{
  const facts = await groupText('比赛与事实');
  let ok = Boolean(facts); const det = [];
  for (const c of ['防剧透档位 严格保护', '防剧透档位 平衡陪看', '防剧透档位 快速资讯']) {
    const r = await btnRect(c);
    if (!r) { ok = false; det.push(`${c}不存在`); continue; }
    if (r.bottom > vp.h) { ok = false; det.push(`${c}底部${Math.round(r.bottom)}>${vp.h}`); }
  }
  const end = await btnRect('结束本场');
  if (!end) { ok = false; det.push('结束按钮不存在'); } else if (end.bottom > vp.h) { ok = false; det.push(`结束底部${Math.round(end.bottom)}>${vp.h}`); }
  rec(1, ok, ok ? `首屏含事实与三档+结束（${vp.w}×${vp.h}）` : det.join('；'));
}
{
  const facts = (await groupText('比赛与事实')) || '';
  const hasState = /比赛状态|暂不可确认|已确认|比分/.test(facts);
  const fake = /0\s*:\s*0/.test(facts) && /暂不可确认/.test(facts);
  rec(2, hasState && !fake, hasState ? '事实与状态同屏，无冒充比分' : '未读到事实文本');
}
{
  let ok = true; const det = [];
  for (const [label2, want] of [['防剧透档位 平衡陪看', 'balanced'], ['防剧透档位 快速资讯', 'fast'], ['防剧透档位 严格保护', 'strict']]) {
    if (!(await tap(label2))) { ok = false; det.push(`${label2}点不到`); continue; }
    const j = JSON.parse(await sessionJson());
    if (j.spoiler_mode !== want) { ok = false; det.push(`${label2}→${j.spoiler_mode}`); }
  }
  rec(3, ok, ok ? '三档切换后 spoiler_mode 依次变化' : det.join('；'));
}
{
  let ok = true; const det = [];
  for (const m of ['呈现方式 文字优先', '呈现方式 安静陪看', '呈现方式 紧凑陪看', '呈现方式 舞台陪看']) {
    if (!(await tap(m))) { ok = false; det.push(`${m}点不到`); }
  }
  rec(4, ok && Boolean(await btnRect('呈现方式 文字优先')), ok ? '四档逐一点过' : det.join('；'));
}
{
  const clicked = await tap('开启声音');
  await sleep(700);
  const now = await btnRect('关闭声音');
  if (now) await tap('关闭声音');
  rec(5, clicked && Boolean(now), now ? '开启声音后入口变为关闭声音' : '声音入口状态未变化');
}
rec(6, null, '未执行：键盘焦点环需人工（见 README 第 6 步）');
{
  await send('Emulation.setDeviceMetricsOverride', { width: 640, height: 372, deviceScaleFactor: 2, mobile: false });
  await sleep(1000);
  const end = await btnRect('结束本场');
  const chip = await btnRect('防剧透档位 严格保护');
  const ok = Boolean(end) && Boolean(chip) && end.top >= 0 && end.bottom <= 372;
  rec(7, ok, ok ? '等价 640×372@2 下结束可见' : `结束 ${JSON.stringify(end)}`);
  await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 745, deviceScaleFactor: 1, mobile: false });
  await sleep(500);
}
{
  const clicked = await tap('结束本场');
  await sleep(1200);
  const j = JSON.parse(await sessionJson());
  const ok = clicked && j.state === 'ended';
  rec(8, ok, ok ? '结束一次生效，state=ended' : `点击=${clicked} state=${j.state}`);
}

console.log(JSON.stringify({ label: label || 'macos', results }, null, 2));
ws.close();
proc.kill();
try { rmSync(profile, { recursive: true, force: true }); } catch {}
process.exit(0);
