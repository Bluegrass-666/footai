# macOS 矩阵一键包

> 用途：在负责人的 Mac 上重跑 Web 矩阵的两格（macOS · Chrome / Safari）。
> 本机（Windows）无法执行 macOS 两格；这个包把能自动化的部分固定下来，剩下的两步人工补齐。

## 前置

| 项 | 要求 |
|---|---|
| 系统 | macOS（Chrome 格任意版本；Safari 格用系统 Safari） |
| 工具 | Docker Desktop、Go 1.27+、Flutter 3.50+、Python 3、**Node ≥ 22**（内置 WebSocket）、PowerShell 7（`brew install --cask powershell`） |
| 仓库 | 克隆到本地，`cp .env.example .env.local` |
| 构建 | `apps/companion_client/build/web` 已存在（脚本会自动构建；也可先 `flutter build web`） |

## 一、起服务（两个格子共用）

```bash
pwsh scripts/dev-up.ps1
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate
pwsh scripts/check-services.ps1 -KeepRunning    # 八个服务留在后台
```

确认：`curl -s http://127.0.0.1:8080/healthz` 返回 200。

## 二、macOS · Chrome 格（自动）

```bash
bash scripts/macos-runner/run-chrome.sh
```

脚本会：起 5173 静态服务 → 建临时会话 → 用 CDP 跑第 1–5、7、8 步 → 输出 JSON 到
`docs/acceptance/macos-chrome-result-<时间>.json`。

**第 6 步（键盘）脚本不做**，请在同一台 Mac 上补：

```bash
cd apps/companion_client && flutter run -d chrome
```

进入本场后只用键盘：Tab 依次到 档位三档 → 声音 → 呈现方式四档 → 共享显示 → 资料与偏好 →
文字提问 → 结束；确认每个控件有**独立描边环**，Enter 生效后 Tab 继续前进。把结论写进报告。

## 三、macOS · Safari 格（人工）

没有可靠的 CDP 通道，Safari 请按 `safari-检查单.md` 人工执行（约 15 分钟）。
如需自动化，只能走 `safaridriver`（需先 `safaridriver --enable` 并输入管理员密码）；
本包**不提供** Safari 自动化脚本，避免给出未经验证的东西。

## 四、回填报告

1. 复制 `docs/acceptance/CP6-web-windows-chrome-20261201.md` 为
   `CP6-web-macos-chrome-<YYYYMMDD>.md` / `CP6-web-macos-safari-<YYYYMMDD>.md`；
2. 把 JSON 里每步的 `ok/detail` 填进表格；第 6 步按人工结果填；
3. 结论规则：
   - 1–5、7、8 全过且第 6 步人工通过 → **通过**；
   - 任一步未执行 → **部分通过**，在"未执行项"里写清；
4. 报告里必须写明：执行方式（CDP 自动化 / 人工）、浏览器版本、实际视口。

## 五、局限（写进报告，不要省略）

- 第 6 步的焦点描边环无法自动断言（Windows 侧已试过 CDP Accessibility 与 DOM 焦点，均拿不到 Flutter 画布的焦点）；
- Chrome 格跑的是 headless，实际视口与 `--window-size` 有差异（脚本会把实际值打进 JSON）；
- Safari 格是人工，结论强度低于自动化断言。
