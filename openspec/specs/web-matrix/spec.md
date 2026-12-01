# web-matrix Specification

## Purpose

定义"在别人的机器上也成立"这件事怎么被证明：四格浏览器矩阵（Windows/macOS × 两种引擎）各自给出一格结论，通过必须附浏览器版本、时间与步骤结果，没跑过的格子只能写"未验证"，53 §11.3 的 V1–V15 每条都要有归属。它存在的理由是：只在一台机器的一个浏览器里通过，等于只证明了一半。

## Requirements

### Requirement: 矩阵 MUST 为四格且每格有结论

矩阵 MUST 覆盖 Windows Chrome、Windows Edge、macOS Chrome、macOS Safari 四格。每格的结论 MUST 为"通过"或"未验证"之一，MUST NOT 留空、MUST NOT 用"大概可用"一类措辞。

#### Scenario: 未执行的格子

- **WHEN** macOS 两格尚未在负责人机器上执行
- **THEN** 报告写入"未验证"并注明原因与所需条件

#### Scenario: 通过必须有证据

- **WHEN** 某格结论为通过
- **THEN** 同时记录浏览器版本、执行时间与逐项步骤结果

### Requirement: 通过 MUST NOT 越过实际执行

报告 MUST NOT 把未执行的步骤写成已通过；部分步骤失败时该格 MUST 记为"未通过"并列出失败项，MUST NOT 折中写成"基本通过"。

#### Scenario: 一步失败

- **WHEN** 某格内"键盘可达结束按钮"失败
- **THEN** 该格记为未通过，并写明失败步骤

### Requirement: 控制不可达 MUST 触发全局收敛

任一格出现"控制不可达"（无法用键盘或触摸到达结束、当前档位或静音）时，客户端 MUST 全局退回文字优先，并 MUSH 把该问题列为阻断项；MUST NOT 为通过矩阵而放宽控制。

#### Scenario: 某平台控制不可达

- **WHEN** 某格发现结束入口不可达
- **THEN** 报告标为阻断，客户端默认呈现收敛到文字优先，并另开修复

### Requirement: V1–V15 MUST 每条有归属

53 §11.3 的 15 条验收情境 MUST 每条映射到具体用例（w 编号）、矩阵格或确定性命中测试之一；MUST NOT 出现无人负责的条目。

#### Scenario: 归属表完整

- **WHEN** 审阅矩阵报告
- **THEN** 能查到 V1–V15 每条的归属与当前结论

### Requirement: 矩阵执行 MUST NOT 需要新的工具链依赖

矩阵执行 MUST 只用仓库已有工具（PowerShell 7、Flutter、已安装的浏览器）；MUST NOT 为执行矩阵引入新的运行时或浏览器自动化依赖。

#### Scenario: 执行环境

- **WHEN** 在干净检出上执行矩阵脚本
- **THEN** 不需要安装 Node 依赖或额外浏览器，脚本自报缺件并退出码 2

### Requirement: 语义树开启 MUST 由矩阵脚本自动检查

`scripts/web-matrix.ps1` MUST 在 web 构建成功后自动检查页面在浏览器里已经生成语义树：起本地静态服务，用本机浏览器的无头模式加载页面并读取 DOM，断言其中存在 `flt-semantics` 节点。检查失败 MUST 让脚本以非零退出码结束，并打印能定位问题的摘要（DOM 长度、前若干字符、明确的失败原因）。

机器上没有可用浏览器时，该项 MUST 记为跳过并打印「未验证」，MUST NOT 计入通过数，也 MUST NOT 因为跳过就让整体显示为成功。该检查 MUST NOT 引入新的工具链依赖：MUST NOT 安装 Playwright 之类自动化库，MUST NOT 新增 `package.json`。

#### Scenario: 语义树被关掉时门禁变红

- **WHEN** 有人去掉 `ensureSemantics` 并重新构建
- **THEN** 矩阵脚本该项失败、退出码非零，输出指出页面里没有 `flt-semantics`

#### Scenario: 没有浏览器时显式跳过

- **WHEN** 运行机器上既没有 Chrome 也没有 Edge
- **THEN** 该项显示「跳过（未验证）」，其余检查照常执行，汇总里能看出这一项没有跑
