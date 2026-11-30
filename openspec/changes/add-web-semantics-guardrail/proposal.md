# Proposal

## Why

2026-11-30 发现房间页在浏览器里默认不生成语义树，读屏用户被挡在门外。修法是 `main()` 里在 web 上调用 `ensureSemantics()`，一行初始化。

这种修复最容易在下一次重构里被无声改回去：页面照常打开、`flutter analyze` 干净、widget 测试全绿——因为测试看到的是控件树，不是浏览器无障碍层。只有戴读屏的人才会发现，代价是一整轮真人验收（这次就是这么发现的）。

## What Changes

- 新增一项自动检查：web 构建完成后起本地静态服务，用本机 Chrome 的 `--headless=new --dump-dom` 抓页面 DOM，断言其中存在 `flt-semantics` 节点；不存在即判失败。
- 接入已有门禁：作为 `scripts/web-matrix.ps1` 的一项检查，与「web 构建成功」「确定性无障碍测试全绿」并列参与退出码；失败时打印 DOM 摘要与明确原因。
- **不**引入 Playwright、Nightmare 或 `package.json`：只用本机已安装的浏览器（Chrome，找不到时回退 Edge）和 PowerShell 自带的 `HttpListener`，满足 `web-matrix` 既有的「矩阵执行 MUST NOT 需要新的工具链依赖」。
- 机器上没有可用浏览器时，该项记 **跳过**，退出码不受影响，但输出必须写明"未验证"，不得把跳过说成通过。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `web-matrix`：新增一条 Requirement，要求矩阵脚本自动检查语义树已开启，并规定无浏览器时必须显式跳过而不是静默通过。

## Impact

- 代码：`scripts/web-matrix.ps1`（新增检查与输出）。
- 文档：`docs/acceptance/CP6-screen-reader-check.md` 的"护栏"一节补上检查方式与失败含义。
- 依赖：无新增。用本机 Chrome/Edge 可执行文件；两者都没有时跳过并告警。
- **不改**：业务代码、事实域、删除路径、任何默认值。

## 失败与回退

- 若 `--dump-dom` 在本机拿不到语义节点（headless 与有头行为不一致），先查是不是加载没等够（Flutter 首帧之后才建树），再加等待与重试；仍拿不到就退回静态检查（源码里有 `ensureSemantics` 且被 `kIsWeb` 包住），并在输出里注明这是弱检查。
- 回退不允许删掉检查：宁可留着一条弱检查，也不能让"语义树被关掉"重新变成只有人耳能发现的问题。
