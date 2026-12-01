# Spec Delta

## ADDED Requirements

### Requirement: 同一部署 MUST 同一时刻只允许一个语音会话出声

`services/tts` MUST 维护部署级语音租约：第一个请求合成的会话获得租约，其他会话在租约有效期内 MUST 收到 `409 voice_in_use`，且 MUST NOT 建立合成任务、MUST NOT 占用引擎。同一会话的多段合成 MUST 继续放行。租约 MUST 在 15 秒无新请求后过期，过期后其他会话 MAY 接管。companion MUST NOT 把 `voice_in_use` 计入连续失败或触发冷却；文字 MUST 正常呈现，并 MUST 发出 `session.degraded`（原因 `voice_in_use`）。用户端 MUST 用状态行说明「另一位正在使用声音，本句只有文字」，MUST NOT 使用弹窗或音效。

#### Scenario: 第一个会话获得声音

- **WHEN** 会话 A 请求合成且当前无租约
- **THEN** 合成正常，A 持有租约 15 秒

#### Scenario: 第二个会话被拒

- **WHEN** 租约在 A 手中，会话 B 请求合成
- **THEN** B 收到 `409 voice_in_use`，不建立任务；B 的文字正常，界面出现状态行说明

#### Scenario: 同一会话多段

- **WHEN** A 持有租约并连续请求第 1、2、3 段
- **THEN** 三段都放行，租约持续刷新

#### Scenario: 租约过期后换人

- **WHEN** A 停止请求超过 15 秒后 B 请求合成
- **THEN** B 获得租约并正常出声

#### Scenario: 准入拒绝不计失败

- **WHEN** companion 收到 `voice_in_use`
- **THEN** 不增加失败计数、不进入冷却，文字保留，发出 `session.degraded` 原因 `voice_in_use`
