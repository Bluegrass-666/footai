# security-drill-gates Specification

## Purpose
把身份授权、日志信号与故障演练三道门禁固定到同一验收入口，并让每个故障注入场景都有登记、覆盖来源与明确的可执行/人工状态，避免"演练过"只存在于口头记录里。

## Requirements

### Requirement: 三道路径 MUST 通过同一入口执行

`SEC1`、`SEC2`、`DR1` MUST 可通过 `acceptance.ps1 -Stage <Stage>` 执行，报告落 `docs/acceptance/<Stage>-<YYYYMMDD>.md`。缺失的脚本 MUST 标记为未实现并阻断，MUST NOT 静默跳过。

#### Scenario: 阶段可单独运行

- **WHEN** 执行 `acceptance.ps1 -Stage SEC2`
- **THEN** 运行日志与信号检查并生成 SEC2 报告

#### Scenario: 脚本缺失

- **WHEN** SEC1 声明的场景脚本不存在
- **THEN** 该项标记"未实现"，整体阻断

### Requirement: 未验证 MUST 与通过分开计数

依赖数据库或本机环境的检查在环境缺失时 MUST 记为"未验证"并不计入通过；退出码 MUST 沿用 0/1/3 约定。

#### Scenario: 无数据库

- **WHEN** 未设置 `POSTGRES_DSN` 运行 SEC1 中的数据库单测
- **THEN** 该项为"未验证"，整体不放行

#### Scenario: 环境齐备

- **WHEN** 所有依赖可用
- **THEN** 全部通过时退出码为 0

### Requirement: 每个演练场景 MUST 有登记与覆盖来源

DR-01…DR-12 MUST 在 `operations/drills/README.md` 登记，每项写明来源场景、证据位置、状态（可执行门禁 / 其它阶段覆盖 / 人工演练 / 不适用）与负责人角色。状态为"人工演练"的 MUST 有独立记录文件；"不适用"的 MUST 写明理由。

#### Scenario: 状态缺失

- **WHEN** 某个 DR 没有状态或证据位置
- **THEN** DR1 的登记检查失败

#### Scenario: 人工演练

- **WHEN** 某场景只能人工执行
- **THEN** 记录含不变量、停止条件、用户可见影响、回退与结论

### Requirement: DR1 MUST 只跑演练专用脚本

DR1 MUST 运行演练专用脚本并检查登记完整性；已由其它阶段覆盖的场景 MUST 在登记表标注覆盖来源，MUST NOT 在 DR1 重复运行整组场景。

#### Scenario: 重复场景

- **WHEN** 某 DR 已由 D7 或 RT 阶段覆盖
- **THEN** 登记表标注覆盖阶段，DR1 不重复执行

#### Scenario: 专用演练

- **WHEN** 执行 DR1
- **THEN** 运行 `drill-safety-reverse.ps1` 并检查十二项登记

### Requirement: 演练 MUST 有停止条件与回退

每份演练记录 MUST 写明开始/停止条件、自动收缩、用户可见影响与回退步骤；发现控制失效、资料隔离无法确认或影响真实用户时 MUST 立即停止注入。

#### Scenario: 停止注入

- **WHEN** 演练中出现控制失效或无法确认隔离
- **THEN** 立即停止注入、进入更保守服务级别并登记缺口
