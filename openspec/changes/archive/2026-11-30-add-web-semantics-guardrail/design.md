# Design

## Context

- 现有门禁在 `scripts/web-matrix.ps1`：构建 → 确定性测试 → 起 `HttpListener` 静态服务 → 四格清单 → 汇总，检查项汇总成退出码。
- 仓库有一条既定决定：矩阵走无依赖路线，不引 Playwright、不加 `package.json`（见 `web-matrix` 规格「矩阵执行 MUST NOT 需要新的工具链依赖」）。
- 2026-11-30 的实测经验：页面加载后语义节点数从 0 变为 22，无需任何用户操作；但节点是在首帧之后才出现，读取太早会读到空。
- 本机有 Chrome 158 与 Edge 158，均可 `--headless=new --dump-dom`。

## Goals / Non-Goals

**Goals:**

- 语义树被关掉时，门禁自动变红，不依赖人耳。
- 不新增任何工具链依赖。
- 没浏览器时显式跳过，且汇总里看得见"没跑"。

**Non-Goals:**

- 不做四格的自动化断言（矩阵仍然人工执行，这条只是补一个单点检查）。
- 不检查播报内容、标签文案或焦点顺序（那些靠 widget 测试与人工矩阵）。
- 不替代读屏真人验收。

## Decisions

**D1：用浏览器 `--dump-dom`，不用自动化库。**
`chrome --headless=new --dump-dom --virtual-time-budget=<ms> URL` 把执行完 JS 的 DOM 打到标准输出，直接 grep `flt-semantics` 即可。
备选：静态 grep 源码（太弱，行在但不生效时抓不到）、Playwright（违背无依赖决定）。选前者兼顾真实与零依赖。

**D2：浏览器探测顺序 Chrome → Edge，都找不到就跳过。**
两个都基于 Chromium，`--dump-dom` 行为一致；Edge 只在 Chrome 缺失时兜底。

**D3：等待策略用 `--virtual-time-budget` + 失败重试一次。**
先给 5000ms 虚拟时间；如果 DOM 里没有语义节点，隔 2 秒再抓一次，仍没有才判失败。避免机器慢导致的假红。

**D4：跳过与失败在输出与退出码上分开。**
- 找不到任何浏览器 → `[SKIP] 语义树检查（未验证：没有可用浏览器）`，不计入通过数，退出码不受影响。
- 找到浏览器但 DOM 里没有 `flt-semantics` → `[FAIL]`，脚本非零退出。

**D5：失败输出要能直接定位。**
打印 DOM 长度、是否含 `flutter-view`、是否含 `flt-semantics-placeholder`、以及前 200 字符。三种情况分别指向不同原因：完全没有 Flutter（构建/服务问题）、有占位按钮但无语义树（`ensureSemantics` 没生效）、两者都有（正常）。

## Risks / Trade-offs

- **headless 与有头行为不一致**：若某天 headless 下 Flutter 不建树，会出现假红。回退办法是退回静态检查并在输出里注明弱检查，写进 `CP6-screen-reader-check.md`。
- **虚拟时间不够**：慢机器首帧超过 5 秒会假红；重试一次缓解。若多次出现，改为轮询读取直到出现或超时。
- **端口冲突**：检查复用脚本已有的静态服务端口（5173）；若被占用，沿用现有脚本的行为（先起服务再检查，失败即报端口占用）。
