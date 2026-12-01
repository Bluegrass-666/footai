# Spec Delta

## MODIFIED Requirements

### Requirement: 每条回应 MUST 先由表达许可卡限定

生成或呈现之前 MUST 产出一张表达许可卡，至少含 `allowed_intent`、`tone`、`prohibited_patterns`、`must_offer_exit`、`max_sentences`、`expires_at`、`risk_level`。卡片 MUST 由服务端产出，模型 MUST NOT 修改其中任何字段；模型输出越过卡片时 MUST 被拒绝或降级，MUST NOT 被改写后放行。`risk_level` 缺失时 MUST 按更高一级处理。

#### Scenario: 计划先行

- **WHEN** 一个回合进入生成
- **THEN** 呈现前已存在对应许可卡，且卡上的 `max_sentences` 与实际呈现的句数一致

#### Scenario: 模型越卡

- **WHEN** 模型返回的内容超出卡上的允许意图或句数
- **THEN** 整条丢弃并按降级处理，不截断后放行

#### Scenario: 高等级收缩意图

- **WHEN** 风险级别为 G2 或更高
- **THEN** 卡上不得出现关系性意图；G3 只允许现实支持与退出

#### Scenario: 级别缺失

- **WHEN** 卡片没有 `risk_level`
- **THEN** 按更高一级处理，不按 G0 默认放行
