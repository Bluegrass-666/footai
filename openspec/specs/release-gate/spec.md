# release-gate Specification

## Purpose

定义发布前的证据门禁：九情境与回归必须由一次命令复现，任何未实现或未配置都阻断，放行结论必须区分技术通过与非技术收尾。

## Requirements

### Requirement: 放行门禁 MUST 由单一命令覆盖全部情境

`acceptance.ps1 -Stage D7` MUST 运行 9 个场景脚本、S5 评估回归、契约/红线/词汇检查，以及 D1–D6 交接与决策记录完整性检查；任一项失败、未实现或未配置 MUST 返回非零。

#### Scenario: 全部通过

- **WHEN** 所有检查通过
- **THEN** 命令返回 0，报告生成并含每项结果

#### Scenario: 场景脚本缺失

- **WHEN** 任一声明的情境脚本不存在
- **THEN** 该项标记"未实现"，整体阻断

### Requirement: 证据 MUST 映射到九情境与反向演练

交接记录 MUST 把 45 号 §11.1 的九个情境映射到具体脚本与结果，并 MUST 汇总六项反向演练的结论；MUST NOT 用主路径成功替代反例证据。

#### Scenario: 映射缺失

- **WHEN** 某情境没有对应脚本或结果
- **THEN** 交接标注未验证，不放行

### Requirement: 放行结论 MUST 区分技术门禁与流程收尾

报告与交接 MUST 同时说明：技术门禁是否通过，以及签字、提交、标签、开关是否完成；MUST NOT 用"技术通过"声称"已交付"。

#### Scenario: 未提交但仍全绿

- **WHEN** 所有场景通过但代码未提交、未打标签
- **THEN** 结论写明"技术门禁通过、流程放行未完成"

#### Scenario: 开关仍关闭

- **WHEN** 身份或恢复开关为 false
- **THEN** 交接明确列出能力在默认运行中不可达

### Requirement: 放行阶段 MUST NOT 引入新功能

D7 MUST 只运行既有检查、汇总证据与更新交接；MUST NOT 新增业务行为或放宽既有门禁。

#### Scenario: 试图新增行为

- **WHEN** 放行阶段出现新接口或新字段
- **THEN** 退回上一阶段，不在 D7 合入
