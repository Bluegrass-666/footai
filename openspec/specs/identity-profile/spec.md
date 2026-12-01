# identity-profile Specification

## Purpose

定义"访客完整可用、身份按需建立"的资料边界：谁能拥有资料、资料如何保存/暂停/删除、写操作如何幂等，以及注销与共享设备下的最小披露。

## Requirements

### Requirement: 访客 MUST 无持久资料权

访客主体 MUST 只承载本场控制与安全边界；任何偏好、提醒或共同记录 MUST 要求 `verified` 主体。访客请求保存资料时 MUST 得到明确说明与继续本场的路径，MUST NOT 被自动升级。

#### Scenario: 访客保存偏好

- **WHEN** 访客会话请求保存偏好
- **THEN** 返回 `403 identity_required`，本场控制仍可用，界面不弹第二次施压

#### Scenario: 建立身份

- **WHEN** 用户主动发起身份确认并提交正确的一次性码
- **THEN** 主体原地升级为 `verified`，会话外键不变，本场控制与快照不变

### Requirement: 资料对象 MUST 可解释、可暂停、可删除

保存的资料 MUST 带类型、用途与状态；类型 MUST 来自受支持集合，不得退化为通用资料桶。删除 MUST 先写撤回屏障，再标记删除；已删除对象 MUST 不再出现在列表、详情或后续引用中。

#### Scenario: 保存与删除偏好

- **WHEN** 用户保存一项偏好并随后删除
- **THEN** 列表立即不再包含它；再次更新返回 `410 object_deleted`；墓碑恰好一条

#### Scenario: 不支持的偏好类型

- **WHEN** 请求保存白名单之外的偏好类型
- **THEN** 返回 `422 unsupported_preference`，不落库

### Requirement: 高影响写操作 SHALL 幂等

保存、删除、注销、创建提醒与共同记录 MUST 要求 `Idempotency-Key`；同键同请求 MUST 返回首次结果，同键不同请求 MUST 返回 `409 idempotency_conflict`，不得执行第二次副作用。

#### Scenario: 同键重放

- **WHEN** 用相同键与相同请求体重复保存
- **THEN** 返回首次的状态码与同一对象 id，不新增记录

#### Scenario: 缺少幂等键

- **WHEN** 写操作没有携带幂等键
- **THEN** 返回 `400 idempotency_key_required`，不执行

### Requirement: 私人资料 MUST 受会话与环境约束

私人资料接口 MUST 要求 `X-Watch-Session`；共享显示或共享可见性下服务端 MUST 直接拒绝，MUST NOT 依赖前端隐藏；已删除会话 MUST 返回 410。

#### Scenario: 共享设备

- **WHEN** 会话处于共享显示，客户端请求偏好或主体
- **THEN** 返回 `403 unauthorized_scope`，服务端不返回任何私人字段

#### Scenario: 无会话上下文

- **WHEN** 请求私人资料但缺少 `X-Watch-Session`
- **THEN** 返回 `400 session_required`

### Requirement: 注销 MUST 删除资料并保留最小屏障

注销身份 MUST 先写墓碑，再删除主体、偏好、提醒、共同记录与授权；注销后原会话 MUST 仍可作为访客继续。

#### Scenario: 注销后

- **WHEN** 用户注销身份
- **THEN** 主体与资料行数为 0；墓碑保留；`/subjects/me` 返回 `403 identity_required`；原会话读取仍为 200

### Requirement: 身份路径 MUST 默认关闭

`FEATURE_STABLE_IDENTITY=false` 时身份与资料路由 MUST NOT 注册，访问 MUST 得到 404；测试需要打开时 MUST 仅在测试进程内注入，不得修改默认值。

#### Scenario: 关闭时访问

- **WHEN** 未开启开关时请求 `/v1/subjects/me`
- **THEN** 返回 404，且日志不包含个人数据

### Requirement: 身份确认 MUST 限制失败尝试并在作废后冷却

每次身份确认挑战 MUST 最多接受 5 次失败提交；第 5 次失败时挑战 MUST 立即作废（`used_at` 置位）。自此刻起同一会话 MUST 在 15 分钟内拒绝发起新挑战与任何确认提交，返回 `429 too_many_attempts` 并带 `Retry-After`，且 MUST NOT 比较码值。冷却期满后原挑战仍不可用，正确码 MUST 返回 `400 invalid_code`；新挑战可以重新发起。成功确认 MUST 清零该会话的失败记录。冷却期间 MUST 保持访客本场、文字、控制与结束可用，MUST NOT 追加资料收集或使用角色化挽留。

#### Scenario: 第 5 次失败作废

- **WHEN** 同一挑战连续收到 5 次错误确认码
- **THEN** 该挑战作废；冷却期满后再提交原正确码返回 `400 invalid_code`

#### Scenario: 冷却期确认被拒

- **WHEN** 挑战作废后的冷却期内提交正确码
- **THEN** 返回 `429 too_many_attempts` 与 `Retry-After`，不比较码值

#### Scenario: 冷却期拒绝发起

- **WHEN** 挑战作废后 15 分钟内请求新的身份确认
- **THEN** 返回 `429 too_many_attempts` 与 `Retry-After`，不创建挑战

#### Scenario: 冷却期满恢复

- **WHEN** 自挑战作废起满 15 分钟
- **THEN** 允许发起新挑战；成功确认后该会话失败记录清零

#### Scenario: 失败不影响本场

- **WHEN** 用户处于失败或冷却状态
- **THEN** 快照、控制、仅文字与结束仍可用，响应不含额外资料或挽留文案

### Requirement: 整场删除 MUST 由持有该会话凭据的请求发起

`POST /v1/privacy/deletions` MUST 携带 `X-Watch-Session`，且 MUST 与请求体 `session_id` 一致。缺失 MUST 返回 `400 session_required`；不一致 MUST 返回 `404 session_not_found`，且 MUST NOT 建立墓碑。访客 MUST 仍可删除自己的本场；凭据 MUST NOT 写入日志。

#### Scenario: 访客删除自己的本场

- **WHEN** 访客会话的请求头与请求体指向同一会话
- **THEN** 返回 200，先立墓碑再清理

#### Scenario: 缺失凭据

- **WHEN** 请求体带会话 ID 但不带请求头
- **THEN** 返回 `400 session_required`，不建立墓碑

#### Scenario: 头与体不一致

- **WHEN** 请求头是会话 A、请求体是会话 B
- **THEN** 返回 `404 session_not_found`，B 不建立墓碑、不被删除
