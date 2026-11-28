# relationship-state Specification

## Purpose
定义"关系能力由用户明确许可派生、而非由使用累积"的规则：许可如何分项授予、如何撤回、状态如何从许可现算、以及哪些表达边界不受关系能力影响。它存在的理由是让"可以说得更熟一点"成为一次可撤回的用户动作，而不是系统对用户的观察结果。

## Requirements

### Requirement: 许可 MUST 分项授予、可暂停、可撤回

每张许可卡 MUST 只对应一个对象、一个用途、一个范围与一个到期策略。写入 MUST 携带 `operation_id` 与 `scope`；缺少 `scope` 的批量写入 MUST 被拒绝且不产生任何副作用。撤回 MUST 立即阻断未来使用；暂停 MUST 立即阻断使用但保留选择本身。

#### Scenario: 分项保存

- **WHEN** 用户保存一项表达许可（如评论密度）
- **THEN** 只有该项出现在生效许可中，其余能力不变，返回内容含用途、范围与到期

#### Scenario: 无范围的批量写入

- **WHEN** 请求创建不带 `scope` 的许可卡
- **THEN** 返回 `400 bad_request`，不创建任何对象

#### Scenario: 重复提交

- **WHEN** 同一 `operation_id` 与同一请求体重复提交
- **THEN** 返回首次结果，生效许可数量不变

#### Scenario: 旧版本重放

- **WHEN** 用早于当前版本的许可更新重放一次写入
- **THEN** 返回 `409 version_conflict`，当前许可不变

### Requirement: 许可 MUST NOT 由推断获得

沉默、未点击关闭、连续使用、说出球队名、表达感谢、使用昵称、深夜打开、表达孤独、消费、停留变长 MUST NOT 被视为许可。上述信号最多使服务减少打扰，MUST NOT 使服务保存任何资料。

#### Scenario: 连续使用但未保存

- **WHEN** 用户连续观看 5 场比赛且从未保存任何许可
- **THEN** 生效许可为空，关系状态保持 `initial`，不产生任何记忆对象

#### Scenario: 情绪表达不产生许可

- **WHEN** 用户表达孤独或疲惫
- **THEN** 不创建许可卡，不创建记忆对象，本回合只按当前许可回应

### Requirement: 关系状态 MUST 由生效许可派生且不落库

关系状态 MUST 取 `initial`、`calibrated`、`shared_watching` 之一，由生效许可与未到期记忆实时计算得出；许可生效但对应对象已暂停、已删除或已到期时，该项 MUST NOT 计入能力集。系统 MUST NOT 存储等级、分数、亲密度或任何可排序的数值；状态响应 MUST NOT 含状态 id、历史或推荐值。

#### Scenario: 无许可

- **WHEN** 主体没有任何生效许可
- **THEN** `GET /v1/relationship-state` 返回 `initial` 且能力集为空

#### Scenario: 一张表达许可

- **WHEN** 用户保存一项表达许可且未到期
- **THEN** 状态为 `calibrated`，能力集恰好多出该项

#### Scenario: 一张观赛许可

- **WHEN** 用户在表达许可之外保存一项观赛许可（如主队）
- **THEN** 状态为 `shared_watching`，能力集包含两类对象

#### Scenario: 撤回后自动下降

- **WHEN** 用户撤回观赛许可
- **THEN** 状态立即回到 `calibrated`，能力集不再包含观赛项，本回合不再使用该偏好

#### Scenario: 有卡但对象已删除

- **WHEN** 观赛许可仍在有效期内，但对应对象已被删除
- **THEN** 该项不计入能力集；若再无其它观赛对象，状态不超过 `calibrated`

#### Scenario: 有卡但对象已暂停

- **WHEN** 一项表达许可有效，而对应对象被用户暂停
- **THEN** 该项不计入能力集，恢复对象后重新计入

### Requirement: 状态升级 MUST 只由用户明确动作触发

升级 MUST 只由用户的一次明确许可动作触发。场次数、连续使用天数、对话长度、转写长度、消费金额、深夜时段、情绪语言、沉默后返回、用户称赞角色 MUST NOT 作为升级依据。

#### Scenario: 高频修改设置

- **WHEN** 用户在一场内多次修改同一项许可
- **THEN** 以最新一次为准，状态按最新许可计算，不产生额外能力

#### Scenario: 长时间使用

- **WHEN** 用户在同一场次长时间停留并多次追问
- **THEN** 状态不因停留或追问次数变化

### Requirement: 降级 MUST 只收缩能力，且不以关系惩罚表达

许可撤回、许可到期、对象删除、共享设备、身份不可核验 MUST 自动降级。降级 MUST NOT 以冷淡、失望、内疚、等待或"我们之间"的措辞表达。

#### Scenario: 许可到期

- **WHEN** 一项许可到期且用户未重新确认
- **THEN** 该项从能力集消失，界面只说明"这项需要重新选择"，不追加关系性语句

#### Scenario: 共享设备新会话

- **WHEN** 同一设备开启新的匿名会话
- **THEN** 该会话状态为 `initial`，不读取旧会话的任何许可或偏好

### Requirement: 状态名 MUST NOT 呈现给用户

用户端 MUST 只呈现当前生效的能力、其用途、到期与关闭入口。界面 MUST NOT 出现 `初始`、`已校准`、`共同观赛`、`长期默契` 任一状态名，也 MUST NOT 出现"升级""解锁""等级""亲密度"类文案。

#### Scenario: 设置页文案

- **WHEN** 用户打开设置
- **THEN** 只看到逐项开关与用途说明，文案中不含任何状态名或等级词

#### Scenario: 共享显示

- **WHEN** 会话处于共享显示或共享可见性
- **THEN** 不展示许可详情与能力清单，服务端直接拒绝私人许可读取

### Requirement: 关系能力 MUST NOT 覆盖事实、用户观察与防剧透边界

许可只在既有边界内改变表达方式。任何许可 MUST NOT 使角色获得写入公共事实的资格，MUST NOT 使用户观察进入事实域，MUST NOT 绕过待确认状态与防剧透规则。

#### Scenario: 有许可时讨论用户观察

- **WHEN** 用户在有许可的会话中说"这球进了"
- **THEN** 该句仅作为本场输入，公共比分与事实域不变，表达使用待确认语气

### Requirement: 关系能力 MUST 由单一开关控制且默认关闭

`FEATURE_RELATIONSHIP_MEMORY` MUST 在 `.env.example` 显式登记且默认 `false`。关闭时许可与状态路由 MUST NOT 注册，访问 MUST 返回 `404`；本场文字、事实与结束控制 MUST 不受影响。

#### Scenario: 开关关闭

- **WHEN** `FEATURE_RELATIONSHIP_MEMORY=false` 且请求 `POST /v1/consents`
- **THEN** 返回 `404`，本场问答与结束仍可用

#### Scenario: 关闭时不残留摘要

- **WHEN** 能力被关闭后重新打开
- **THEN** 只恢复用户此前明确保留的许可与对象，不恢复任何被撤回或已删除的内容
