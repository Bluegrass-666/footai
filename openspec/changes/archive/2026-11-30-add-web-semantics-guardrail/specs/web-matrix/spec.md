# Spec Delta

## ADDED Requirements

### Requirement: 语义树开启 MUST 由矩阵脚本自动检查

`scripts/web-matrix.ps1` MUST 在 web 构建成功后自动检查页面在浏览器里已经生成语义树：起本地静态服务，用本机浏览器的无头模式加载页面并读取 DOM，断言其中存在 `flt-semantics` 节点。检查失败 MUST 让脚本以非零退出码结束，并打印能定位问题的摘要（DOM 长度、前若干字符、明确的失败原因）。

机器上没有可用浏览器时，该项 MUST 记为跳过并打印「未验证」，MUST NOT 计入通过数，也 MUST NOT 因为跳过就让整体显示为成功。该检查 MUST NOT 引入新的工具链依赖：MUST NOT 安装 Playwright 之类自动化库，MUST NOT 新增 `package.json`。

#### Scenario: 语义树被关掉时门禁变红

- **WHEN** 有人去掉 `ensureSemantics` 并重新构建
- **THEN** 矩阵脚本该项失败、退出码非零，输出指出页面里没有 `flt-semantics`

#### Scenario: 没有浏览器时显式跳过

- **WHEN** 运行机器上既没有 Chrome 也没有 Edge
- **THEN** 该项显示「跳过（未验证）」，其余检查照常执行，汇总里能看出这一项没有跑
