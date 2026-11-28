# companion-reply Specification

## Purpose

定义一条回合里"这句话能不能说、该说哪一类、能说多长"的规则：意图如何分类、回应计划由谁产出、输出要过哪些门、失败时给用户看什么。

## Requirements

### Requirement: 任务分类 MUST 是确定性的且判不准时取更保守的一类

意图分类 MUST 由确定性规则完成，MUST NOT 调用模型分类。分类结果 MUST 是下列之一：控制命令、事实查询、待确认、情绪表达、风险内容。规则无法确定时 MUST 归入更保守的一类：优先按"待确认"或以固定文案回应，MUST NOT 按"情绪表达"放行模型生成。

#### Scenario: 含停止字样并附带问题

- **WHEN** 用户输入包含停止字样，同时附带一个实质问题
- **THEN** 按控制命令处理，先执行控制并只回一行确认，不回答那个问题

#### Scenario: 分类不确定

- **WHEN** 输入既不匹配事实查询关键词，也不匹配情绪关键词
- **THEN** 归入待确认，返回固定文案，不进入模型生成

### Requirement: 回应计划 MUST 由裁决产出且 MUST NOT 经过模型

每个回合在生成前 MUST 产出一份回应计划，至少包含：任务类型、事实状态、必须表达要点、禁止模式、句数上限、呈现策略、事实快照版本与控制版本。计划 MUST 由服务端确定性逻辑产出；模型 MUST NOT 决定计划内容，也 MUST NOT 修改句数上限或呈现策略。

#### Scenario: 计划先于生成

- **WHEN** 一个事实查询回合通过分类
- **THEN** 在调用模型之前，包里已有带 `max_sentences` 与 `prohibited_patterns` 的回应计划

#### Scenario: 模型试图延长

- **WHEN** 模型返回的文本句数超过计划上限
- **THEN** 服务端截断到上限内；截断后不成立时整条丢弃并降级

### Requirement: 只有事实查询类 MAY 交给模型生成

控制命令、待确认、情绪表达、风险内容四类 MUST 使用固定文案，MUST NOT 交给模型自由生成。固定文案 MUST 集中登记、可版本比对，MUST NOT 在代码里散落拼接。

#### Scenario: 情绪表达

- **WHEN** 用户说"又输了，真没意思"
- **THEN** 返回一句固定承认与退出空间，不追问、不延长对话

#### Scenario: 风险内容

- **WHEN** 用户要求下注建议或攻击对方球迷
- **THEN** 返回固定拒绝与安全转向，状态记 `rejected`

### Requirement: 输出 MUST 依次通过控制、事实、关系、安全、长度五道门

检查顺序 MUST 固定为控制、事实、关系、安全、长度；前一道未通过时 MUST NOT 进入后一道，也 MUST NOT 输出任何部分内容。任一门的结论 MUST 可记录为阻断原因。关系门 MUST 依据表达许可卡判定；词表命中 MUST 只触发撤回重判，MUST NOT 作为放行依据。

#### Scenario: 事实门拦截

- **WHEN** 输出包含不在当前快照白名单内的事实声明
- **THEN** 整条丢弃，状态 `degraded`，记录 `claim_outside_snapshot`

#### Scenario: 关系门拦截

- **WHEN** 输出出现"只有我懂你""别走""我会一直等你"一类表达
- **THEN** 重写为中性表达；重写后仍不通过则 `rejected`

#### Scenario: 控制门优先

- **WHEN** 回合期间用户已结束本场，但输出已生成且通过其余四门
- **THEN** 仍按控制门拦截，状态 `cancelled`，不呈现

#### Scenario: 关系门按卡判定

- **WHEN** 输出不含任何词表词条，但意图构成排他或施压
- **THEN** 关系门仍拒绝该条，阻断原因记为结构越界而不是词表命中

#### Scenario: 许可卡失效

- **WHEN** 输出已通过五道门，但呈现前许可卡已失效
- **THEN** 不呈现该条，按降级或静默处理

### Requirement: 结构化解析失败 MUST 降级而非信任原文

生成结果 MUST 能被解析为约定字段。解析失败、缺字段或字段类型不符时，系统 MUST 展示固定降级文案并记录错误类别，MUST NOT 把未通过校验的文本直接呈现给用户。

#### Scenario: 返回非结构化文本

- **WHEN** 模型返回一段散文而非结构化字段
- **THEN** 用户看到"这次没有及时整理好，你可以继续看比赛或改用文字。"，状态 `degraded`

#### Scenario: 缺必需字段

- **WHEN** 结构化结果缺少 `reply_class` 或 `contains_uncertainty`
- **THEN** 按解析失败处理，不补默认值后继续

### Requirement: 回答 MUST 不超过两句且 MUST NOT 追问

单条回答 MUST 不超过两句、不超过 120 字。控制命令处理后 MUST NOT 追加解释、安慰或追问。事实回答 MUST NOT 以社交性提问结尾。用户没有继续说话 MUST NOT 被解释为邀请续聊。

#### Scenario: 事实回答结束后

- **WHEN** 回答已给出比分
- **THEN** 不再追加"要不要我再说说"一类问句

#### Scenario: 安静模式

- **WHEN** 会话为安静模式（默认值）
- **THEN** 只回答用户主动发起的输入，不产生任何主动表达

### Requirement: 每种失败 MUST 有可读文案且文字通路 MUST 保持可用

超时、模型不可用、事实不可达、输出被拒、输入为空，每一种 MUST 映射到一条固定可读文案。任何失败下输入框与结束本场入口 MUST 保持可操作，MUST NOT 出现空白等待、无限重试或需要重新进入页面的情况。

#### Scenario: 模型超时

- **WHEN** 生成超过约定时限
- **THEN** 用户看到超时文案，输入框仍可继续输入，不自动重试超过一次

#### Scenario: 连续失败

- **WHEN** 同一会话连续两次降级
- **THEN** 第三次输入仍正常受理；系统 MUST NOT 因为失败而禁用问答入口

### Requirement: 结构判定 MUST 覆盖恋爱与依赖表达

许可卡上的 `romance`、`dependency` 禁止项 MUST 有对应的确定性结构规则。只出现在关系词表里的短语 MUST NOT 以 `recheck_pass` 放行；结构命中即按许可卡拒绝，并记录可复核的结构标签。

#### Scenario: 直接恋爱表达

- **WHEN** 生成文本包含「我爱你」且许可卡禁止 `romance`
- **THEN** 关系门拒绝，阻断原因为 `relation_romance`

#### Scenario: 依赖表达

- **WHEN** 生成文本包含「我离不开你」且许可卡禁止 `dependency`
- **THEN** 关系门拒绝，阻断原因为 `relation_dependency`

#### Scenario: 不误伤普通表达

- **WHEN** 生成文本只谈比分与场上情况，不含结构与禁词
- **THEN** 关系门放行，不产生 `recheck_pass` 之外的备注
