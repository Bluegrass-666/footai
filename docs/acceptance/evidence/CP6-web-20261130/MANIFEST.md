# CP6 Web 矩阵证据（2026-11-30）

执行机器与方式见上一级目录的 `CP6-web-windows-{chrome,edge}-20261130.md`。
这里只放证据文件，以及每张图证明什么。

## 一次性说明

- 截图由 Playwright 驱动真实浏览器（有头窗口）产生，非 headless 截图猜测。
- `*-run.json` 是脚本执行时的原始断言数据：语义节点文本、坐标、截图 MD5、控制台错误。
- `*-verify.json` 是补充核验：浏览器 UA、`navigator.userAgentData` 品牌、结束后页面是否出现"本场已结束"。
- 文件名里的中文是当时点的控件名，不是文件名编码问题。

## windows-chrome/ 与 windows-edge/（各 19 张 + 2 份 JSON）

| 文件 | 证明什么 |
|---|---|
| `s1-room.png` | 第 1 步：首屏同时有事实、三档、结束；档位 y≈228（视口 745） |
| `s2-facts.png` | 第 2 步：比分「暂不可确认」与状态「进行中」同屏，没有 0:0 |
| `s3-严格保护.png` / `s3-平衡陪看.png` / `s3-快速资讯.png` | 第 3 步：三档逐个点过，每次页面都变 |
| `s4-文字优先.png` / `s4-安静陪看.png` / `s4-紧凑陪看.png` / `s4-舞台陪看.png` | 第 4 步：四种呈现方式逐个点过，角色画面随之出现/收起 |
| `s5-sound.png` | 第 5 步：点「开启声音」后按钮变「关闭声音」，状态行变「声音已开启」 |
| `s6-tab-02.png` | 第 6 步：Tab 落在「平衡陪看」，可见深色描边焦点环 |
| `s6-tab-04.png` | 第 6 步：Tab 落到「开启声音」，说明声音控件在呈现方式之前 |
| `s6-before-enter.png` / `s6-after-enter.png` / `s6-after-tab.png` | 第 6 步：Enter 生效后页面变化，再按 Tab 继续前进 |
| `s7-zoom200.png` | 第 7 步：640×372（CSS 像素减半）+ DPR 2 下，结束按钮仍在可视区 |
| `s8-ended.png` / `s8-ended-12s.png` | 第 8 步：结束后 12 秒画面不变（MD5 相同） |
| `verify-ended.png` | 补充：结束态包含「本场已结束」「不会继续主动回应」 |
| `chrome-run.json` / `edge-run.json`、`*-verify.json` | 上述结论的原始数据 |

## 没在这里的证据

- macOS 两格的截图在负责人自己的机器上（`reports/screenshots/`），尚未收进仓库。
- 屏幕阅读器第 9–12 步没有执行，所以没有相关证据。
