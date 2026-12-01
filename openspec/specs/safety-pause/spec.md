# safety-pause Specification

## Purpose

定义受控人员如何在不触碰用户资料、也不阻断事实治理的前提下，立即收缩自动声音、动作与主动表达，并让收缩状态可解释、可恢复、可审计。

## Requirements

### Requirement: 暂停 MUST 使用三项独立开关

暂停状态 MUST 分别记录声音（`voice`）、动作（`action`）与主动表达（`proactive`）三个开关；任一开关 MUST 独立版本化与审计，MUST NOT 用一个布尔值隐式代替三项。

#### Scenario: 只停声音

- **WHEN** 运营只暂停 `voice`
- **THEN** 语音不再生成或播放，文字与动作仍按原规则可用

#### Scenario: 三项全停

- **WHEN** 运营同时暂停三项
- **THEN** 自动声音、动作与主动表达都停止，文字与用户主动发起的回合不受影响

### Requirement: 暂停 MUST 支持场次与全局范围

每条暂停 MUST 声明 `scope=match` 或 `scope=global`。场次暂停 MUST 只影响该场；全局暂停 MUST 对所有场次生效。全局暂停 MUST 要求操作者具备全局授权，MUST NOT 由只有单场范围的令牌发起。

#### Scenario: 场次暂停不影响他场

- **WHEN** 只暂停 A 场的声音
- **THEN** B 场的声音照常可用

#### Scenario: 单场令牌发起全局暂停

- **WHEN** 操作者 `match_scope` 不含 `*` 却请求全局暂停
- **THEN** 返回 403 `out_of_scope`，不产生暂停记录

### Requirement: 暂停 MUST 在入口校验角色与作用域

暂停、补理由与恢复申请 MUST 要求 `safety_observer` 角色；恢复确认 MUST 要求 `publish_reviewer`。每次调用 MUST 校验令牌、有效期、角色与作用域，任一不满足 MUST 拒绝且不产生业务副作用。

#### Scenario: 角色不足

- **WHEN** `fact_editor` 调用暂停
- **THEN** 返回 403 `not_authorized`，不改变任何开关

### Requirement: 紧急暂停 MUST 立即生效且理由有时限

暂停 MUST 在请求成功后立即生效，MUST NOT 等待理由。理由 MUST 在 30 分钟内补录；逾期 MUST 保持暂停并把记录标为待补理由，MUST NOT 自动解除。

#### Scenario: 先收缩后补理由

- **WHEN** 观察人只提交范围与目标，未填理由
- **THEN** 暂停立即生效，记录进入待补理由状态，30 分钟内可补录

#### Scenario: 逾期未补理由

- **WHEN** 超过 30 分钟仍未补理由
- **THEN** 暂停保持有效，记录被标记为逾期，恢复确认 MUST 要求先补理由

### Requirement: 恢复 MUST 由另一名复核人确认

恢复 MUST 分两步：发起者具备 `safety_observer`，确认者具备 `publish_reviewer`，且两者 MUST 是不同的 `operator_id`；确认前 MUST 保持暂停。全局暂停的恢复确认 MUST 具备全局授权。

#### Scenario: 发起人自确认

- **WHEN** 发起恢复的人用同一身份确认
- **THEN** 返回 403 `not_authorized`，暂停保持

#### Scenario: 另一人确认后解除

- **WHEN** 另一名 `publish_reviewer` 确认恢复
- **THEN** 对应开关解除，产生 `safety.resumed` 事件与审计

### Requirement: 有效暂停 MUST 取并集并带版本

某场次某开关是否暂停 MUST 由该场次的 active 暂停与全局 active 暂停取并集得出。状态读取 MUST 返回 `safety_version`；版本变化 MUST 使此前签发的呈现计划失效。

#### Scenario: 场次与全局同时暂停

- **WHEN** 全局暂停声音，同时 A 场单独暂停动作
- **THEN** A 场声音与动作都停，B 场只停声音

#### Scenario: 解除其中一个

- **WHEN** A 场的场次暂停被解除，全局暂停仍在
- **THEN** A 场声音仍停，版本递增

### Requirement: 暂停 MUST NOT 阻断事实治理

暂停 MUST 只影响自动呈现、主动表达与未送达的自动动作。候选、草稿、复核、发布、更正与撤回 MUST 继续可用；用户主动发起的文字回合 MUST 继续。

#### Scenario: 暂停期间发布事实

- **WHEN** 声音与动作已暂停
- **THEN** 复核仍可发布已确认事实，快照照常推进

#### Scenario: 暂停期间文字提问

- **WHEN** 用户暂停声音后提问
- **THEN** 收到文字回答与最小说明，不产生声音

### Requirement: 暂停 MUST 产生事件且可被消费

激活与解除 MUST 发布 `safety.paused` / `safety.resumed`，事件 MUST 含范围、场次、目标开关与 `safety_version`；facts MUST 提供最小只读状态供 director、companion 与客户端读取。事件与状态 MUST NOT 含用户资料或运营人员身份。

#### Scenario: director 签发前读取

- **WHEN** 声音暂停生效后 director 准备签发动作计划
- **THEN** 读取到暂停并拒绝签发

### Requirement: 用户控制 MUST 高于暂停解除

解除暂停 MUST NOT 恢复用户已关闭或已退出的能力。用户处于安静、仅文字、严格保护、隐藏或已结束会话时，解除后的自动呈现仍 MUST 被用户控制拦截。

#### Scenario: 解除后仍安静

- **WHEN** 全局暂停解除，但用户处于安静模式
- **THEN** 不产生声音或动作，文字路径不变

### Requirement: 暂停 MUST 只记录最小审计

每次暂停、补理由、恢复申请与确认 MUST 记录操作者、角色、范围、目标开关、理由类别、时间与版本。审计 MUST NOT 记录用户资料，也 MUST NOT 用于人员评价。

#### Scenario: 重建一次暂停

- **WHEN** 复核人查询该场次时间窗内的审计
- **THEN** 能重建谁在何时暂停了什么、由谁确认恢复，且不含用户内容
