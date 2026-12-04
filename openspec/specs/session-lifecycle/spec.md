# session-lifecycle Specification

## Purpose

定义访客本场的时间边界与设备环境，使"到期、暂停、结束"都可被用户理解、被服务端执行，并让迟到动作不能越过这些状态。

## Requirements

### Requirement: 访客会话 MUST 有可见的期限并按时结算

会话 SHALL 在创建时返回绝对期限与当前有效保留时刻（两者取较早者）；到达绝对期限或超过空闲超时后 MUST 结算为 `ended` 且 `ended_reason=expired`，且 MUST NOT 被任何后续动作复活。

#### Scenario: 创建时可见期限

- **WHEN** 用户进入一场比赛
- **THEN** 响应包含 `expires_at` 与 `retained_until`，且用户界面能显示"本场保留到 HH:mm"

#### Scenario: 空闲超时

- **WHEN** 最后活动时间已超过 30 分钟
- **THEN** 下一次读取把会话结算为 `ended/expired`，返回 200 但不提供任何继续写入的能力

#### Scenario: 到期后写入

- **WHEN** 对已到期会话提交控制、暂停、观察或资料操作
- **THEN** 服务端拒绝并返回 `409 session_ended`

### Requirement: 暂停与恢复 SHALL 幂等且不累积

暂停 MUST 把会话置为 `paused` 并记录活动时间；重复暂停 MUST 返回同一状态；恢复 MUST 返回同一份最新控制。暂停 MUST NOT 延长保留期限，也 MUST NOT 在后台累积回合。

#### Scenario: 重复暂停

- **WHEN** 对同一会话连续两次暂停
- **THEN** 两次都返回 200/`paused`，控制版本不变，不产生第二条状态

#### Scenario: 恢复保留选择

- **WHEN** 用户在暂停期间改过控制，然后恢复
- **THEN** 恢复响应包含该最新控制与版本

#### Scenario: 暂停不延长

- **WHEN** 会话在暂停状态下超过空闲或绝对期限
- **THEN** 仍结算为 `ended/expired`

### Requirement: 设备环境 SHALL 是会话属性

显示方式与可见性 MUST 作为会话属性保存；共享可见 MUST 只在共享显示下成立；切回个人显示 MUST 同时收缩可见性。共享显示 MUST NOT 被解释为身份切换。

#### Scenario: 切到共享

- **WHEN** 用户把显示方式改为 `shared`
- **THEN** 可见性同步为 `shared`，会话状态与控制不变

#### Scenario: 个人显示下的共享可见

- **WHEN** 显示方式为 `personal` 时请求可见性 `shared`
- **THEN** 返回 `400 invalid_environment`，不改写用户原有选择

### Requirement: 防剧透档位 SHALL 是会话控制属性

每个本场会话 MUST 持有一个防剧透档位，取值只能是 `strict`、`balanced`、`fast`，默认 `strict`。档位 MUST 随会话保存、随控制版本变化，且 MUST NOT 用任何默认值覆盖另一会话的选择。

#### Scenario: 新会话默认严格保护

- **WHEN** 创建本场会话且未指定档位
- **THEN** 返回 `spoiler_mode=strict` 与初始 `control_version`

#### Scenario: 档位跨会话隔离

- **WHEN** 同一设备上存在两个匿名会话，其中一个改为 `fast`
- **THEN** 另一个会话的档位保持不变

#### Scenario: 结束后不可改

- **WHEN** 对已结束会话提交档位切换
- **THEN** 返回 `409 session_ended`，档位不变

### Requirement: 切换档位 MUST 立即收缩表达资格

从 `fast` 或 `balanced` 切到更保守档位时，本会话尚未交付的关键表达 MUST 失效，后续判定 MUST 使用新档位，MUST NOT 沿用旧结论。

#### Scenario: 切回严格保护

- **WHEN** 会话从 `fast` 切到 `strict`
- **THEN** 本会话尚未交付的关键表达被标记失效，后续判定按 `strict` 执行

### Requirement: 控制变更 MUST 单调推进版本号并作为在途工作的失效判据

停止、静音、切换仅文字、结束本场、收紧防剧透档位等控制变更 MUST 推进会话的控制版本，新版本 MUST 严格大于旧版本。在途的生成、合成与播放 MUST 以控制版本变化作为失效判据。系统 MUST NOT 依据接收时间、到达顺序、客户端声明或本地缓存判断哪个控制更新较新。

#### Scenario: 切换安静

- **WHEN** 用户把会话切到安静
- **THEN** 控制版本加一，尚未呈现的回答与尚未开始的语音请求全部失效

#### Scenario: 旧版本写入

- **WHEN** 客户端用已过期的控制版本提交控制变更
- **THEN** 服务返回版本冲突并拒绝，旧版本 MUST NOT 恢复此前被关闭的能力

#### Scenario: 时序错乱

- **WHEN** 两个控制请求因网络重排而乱序到达
- **THEN** 只有版本更高的生效，系统不按到达先后推断意图

### Requirement: 会话控制端点 MUST 绑定会话凭据

结束、暂停、恢复、控制、设备环境与读取会话的请求 MUST 携带 `X-Watch-Session`，且 MUST 与路径中的会话标识一致。缺失 MUST 返回 `400 session_required`；不一致 MUST 返回 `404 session_not_found` 并 MUST NOT 执行写入。共享显示 MUST NOT 因此被拒：用户仍可结束、静音与切回个人显示。校验 MUST NOT 延迟已表达的结束或静音。

#### Scenario: 缺失凭据

- **WHEN** 不带 `X-Watch-Session` 请求 `PATCH /v1/watch-sessions/{id}/controls`
- **THEN** 返回 `400 session_required`，控制版本不变

#### Scenario: 头与路径不一致

- **WHEN** 请求头是会话 A、路径是会话 B
- **THEN** 返回 `404 session_not_found`，B 的状态与控制版本不变

#### Scenario: 一致才生效

- **WHEN** 请求头与路径都是同一会话并提交静音
- **THEN** 返回 200，控制版本加一

#### Scenario: 共享显示仍可控

- **WHEN** 共享显示的会话带正确凭据请求结束
- **THEN** 返回 200，结束仍然优先

### Requirement: 会话控制 MUST 支持「我的主队」属性

会话控制 MUST 接受可选的主队属性，取值为 `home`、`away` 或缺省（未选）；写入 MUST 走既有控制端点的会话凭据与版本校验，属性变化 MUST 让控制版本单调推进，旧版本写入 MUST 返回冲突而不是覆盖。会话结束后 MUST 拒绝该属性的写入，删除后 MUST NOT 返回。

#### Scenario: 写入主队推进版本

- **WHEN** 用户把主队设为 `home` 并提交当前版本
- **THEN** 会话返回新版本，后续读取包含 `home`

#### Scenario: 旧版本写入

- **WHEN** 客户端用已落后的版本提交主队
- **THEN** 返回版本冲突，主队保持原值

#### Scenario: 结束或删除后写入

- **WHEN** 会话已结束或已删除，客户端再提交主队
- **THEN** 写入被拒绝，且读取不再返回该属性
