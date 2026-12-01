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
