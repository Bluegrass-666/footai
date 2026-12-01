# Web 矩阵汇总（20261129）

- 生成时间：2026-11-29 02:07:40
- 脚本：scripts/web-matrix.ps1 -Platform all
- 脚本自身检查：通过 4 / 失败 0
- 确定性测试用例数（按输出行计）：5
- 四格结论：Windows · Chrome=通过；Windows · Edge=通过；macOS · Chrome=未通过；macOS · Safari=未通过

## 四格

| 格 | 结论 | 报告 |
|---|---|---|
| Windows · Chrome | 通过 | docs/acceptance/CP6-web-windows-chrome-20261129.md |
| Windows · Edge | 通过 | docs/acceptance/CP6-web-windows-edge-20261129.md |
| macOS · Chrome | 未通过 | docs/acceptance/CP6-web-macos-chrome-20261129.md |
| macOS · Safari | 未通过 | docs/acceptance/CP6-web-macos-safari-20261129.md |

> 结论从各格报告读取；已有报告不会被本脚本覆盖，人工回填的结论与证据保留原样。

### 修订（2026-11-30 并入 macOS 两格回填）

macOS 两格已由负责人在 Mac 上执行回填（Chrome 158.0.8127.89 / Safari 26.2，Darwin 25.2.0），两份报告并入后结论为**未通过**：

- 真实缺陷：首屏看不到本场控制三档（需滚动）；Tab 顺序把呈现方式排在本场控制之前；Enter 生效后 Tab 回绕、无法顺序到相邻控件。
- 环境因素（不计为缺陷）：gateway 未设 `VOICE_CAPABILITY`，按 `voice-capability` 规格默认关闭时空房间不出现声音入口，第 5 步因此不可判。
- 方法问题：第 7 步 200% 由 WebDriver 发 Cmd+= 不生效，未执行，需人工验证。

修复项在 `openspec/changes/fix-room-first-screen-and-focus/`。四格矩阵在修复并重跑 macOS 两格前不算闭合。

## V1–V15 归属

| 编号 | 场景 | 归属 | 结论 |
|---|---|---|---|
| V1 | Web 窄窗口进入 | w1 + 格 1/2 | 确定性通过；Windows 两格人工通过（结论见各格报告） |
| V2 | 横竖切换、分屏 | w1 布局重排 | 未验证（需人工） |
| V3 | 严格保护收到呈现动作 | w4 | 确定性通过 |
| V4 | 播放中静音 | w12/w14 | 确定性通过 |
| V5 | 结束后旧动作 | w3 + CP3 既有用例 | 确定性通过 |
| V6 | 实时跳号 | w9 | 确定性通过 |
| V7 | 更正到达 | w8 | 确定性通过 |
| V8 | 拒绝麦克风 | w13 + 格 4 | 确定性通过 / 人工未验证 |
| V9 | 音频中断 | w14；Safari 人工 | 确定性通过 / 人工未验证 |
| V10 | 减少动效 | w11 + 52 st18 | 确定性通过 |
| V11 | 屏幕阅读器 | w16/w19 + 人工 | 确定性通过 / 人工未验证 |
| V12 | 大字体窄屏 | w18 | 确定性通过 |
| V13 | 共享设备切换 | 51/52 既有用例 | 确定性通过 |
| V14 | 舞台资源失败 | w11 | 确定性通过 |
| V15 | 安全收缩 | w3 + 52 降级用例 | 确定性通过 |

"确定性通过"指由脚本层与 widget 测试断言；"人工未验证"指需要真实浏览器或读屏执行，本轮未做。

## 怎么把它变成"通过"

1. 起服务：pwsh scripts/web-matrix.ps1 -Platform all（会打印本地地址），或 cd apps/companion_client; flutter run -d chrome。
2. 按 docs/acceptance/CP6-web-manual-check.md 逐步执行并回填对应 CP6-web-<platform>-<date>.md。
3. macOS 两格由负责人在自己机器执行；执行完把文件带回来，结论才算数。