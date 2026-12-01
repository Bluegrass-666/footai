# stage-degradation Specification

## Purpose

定义表演层"坏的时候"怎么办：资产被下架或过期时如何回退、舞台降到哪一级、降级时用户看到什么，以及坏路径下事实、文字与控制为什么必须仍然可用。它存在的理由是让资产问题只影响动作，永远不影响服务本身。

## Requirements

### Requirement: 资产不可用时 MUST 回退且不得升级替代

签发动作计划前 MUST 校验引用资产：存在、未过期、未下架、带 `fallback_asset`。任一不满足时该动作 MUST 不可用（`no_motion`），舞台 MUST 退到静态或隐藏；MUST NOT 换用更强的替代素材，MUST NOT 加载缓存中的旧素材。

#### Scenario: 资产被下架

- **WHEN** 台账把某资产标记为下架后请求引用它的动作
- **THEN** 该动作不可用，舞台退到静态，文字与控制不受影响

#### Scenario: 资产过期

- **WHEN** 资产的复核日期已过
- **THEN** 该动作不可用，`check-assets.ps1` 同时报错

### Requirement: 舞台 MUST 有 D0–D3 四级降级

舞台降级 MUST 取 D0 正常、D1 低动态、D2 静态、D3 隐藏之一，由可见性、低动态、资产状态与渲染状态共同派生。降级 MUST 只向更保守方向自动前进；恢复到更高级别 MUST 重新读取用户当前选择与设备状态，且 MUST NOT 补播降级期间错过的动作。

#### Scenario: 低动态

- **WHEN** 用户开启低动态或帧时间持续变差
- **THEN** 舞台至少降到 D1，连续动作停止，信息不减少

#### Scenario: 资产缺失

- **WHEN** 目录引用的资产全部不可用
- **THEN** 舞台降到 D2（静态），动作全部停止

#### Scenario: 渲染不可用

- **WHEN** 舞台组件初始化失败或持续渲染异常
- **THEN** 降到 D3（隐藏），文字、控制与结束完整保留

### Requirement: 降级文案 MUST 中性且非角色口吻

降级时用户看到的说明 MUST 是服务口径的中性句子，说明"本场使用了哪种呈现"；MUST NOT 出现失落、抱歉、挽留、"我会想你"一类表达，MUST NOT 把降级解释成角色的情绪。

#### Scenario: 降级提示

- **WHEN** 舞台从 D0 降到 D2
- **THEN** 界面显示一句中性说明，不含角色情绪或致歉

### Requirement: 坏路径下核心任务 MUST 保持可用

任何降级级别下，查看已确认状态、提问、静音、结束、反馈、调整可见性 MUST 可用；MUST NOT 因角色不可用而阻塞其中任何一项。

#### Scenario: 完全隐藏时

- **WHEN** 舞台为 D3
- **THEN** 上述六项全部可用，且不需要角色画面提供任何信息

### Requirement: 下架 MUST 在台账与目录之间保持一致

台账中被标记下架的资产 MUST NOT 再被目录引用；`check-assets.ps1` MUST 把这种引用判为失败。目录与台账不一致时 MUST 以台账为准，并记录一条 `asset.unavailable`。

#### Scenario: 目录引用下架资产

- **WHEN** 目录仍引用一个已下架资产
- **THEN** 台账校验失败，服务端该动作不可用
