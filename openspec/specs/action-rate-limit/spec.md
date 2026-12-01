# action-rate-limit Specification

## Purpose
定义按动作类别的短时限制，使建会话、发起身份确认、发起恢复、刷观察与刷语音都有成本，同时保证结束、静音、删除等用户控制永远不被普通配额拦住。

## Requirements

### Requirement: 限流 MUST 按动作类别且控制类豁免

系统 MUST 对会话建立与会话内昂贵动作分别计数；结束、暂停、恢复、控制、设备环境与删除 MUST NOT 被普通配额拒绝。一类动作超限 MUST NOT 影响其它类别的配额。

#### Scenario: 结束不受限

- **WHEN** 会话的观察或语音配额已经用完
- **THEN** 结束、静音与设备环境请求仍正常返回 200

#### Scenario: 类别独立

- **WHEN** 观察在窗口内超限
- **THEN** 同一会话的身份确认发起仍按自己的配额判断

### Requirement: 会话建立 MUST 有进程级上限

`POST /v1/watch-sessions` MUST 按进程级固定窗口限制，起点为 120 次/分；超限 MUST 返回 `429 too_many_requests` 与 `Retry-After`。计数 MUST NOT 依赖或记录 IP、设备标识或其它用户可识别信息。

#### Scenario: 超限拒绝

- **WHEN** 同一进程一分钟内第 121 次建立会话
- **THEN** 返回 429 与 Retry-After，不创建会话

#### Scenario: 不记录来源

- **WHEN** 建立会话被计数
- **THEN** 计数只包含动作类别与窗口次数，不含 IP 或设备标识

### Requirement: 会话内动作 MUST 按会话计数

身份确认发起 MUST 限制为 10 次/小时/会话，恢复发起 MUST 限制为 10 次/小时/会话，观察提交 MUST 限制为 30 次/分/会话，语音回合 MUST 限制为 10 次/分/观察会话。成功与失败都 MUST 计入。

#### Scenario: 身份发起超限

- **WHEN** 同一会话一小时内第 11 次发起身份确认
- **THEN** 返回 429，不创建新挑战

#### Scenario: 观察超限

- **WHEN** 同一会话一分钟内第 31 次提交观察
- **THEN** 返回 429，快照与控制不受影响

#### Scenario: 语音超限

- **WHEN** 同一会话一分钟内第 11 次创建语音回合
- **THEN** 返回 429，文字路径保持可用

### Requirement: 超限 MUST 返回 429 且语音退回文字

超限响应 MUST 包含 `code=too_many_requests`、中性 `message`、`request_id` 与 `Retry-After`。语音回合超限 MUST 让用户继续使用文字，MUST NOT 因语音配额让整场不可用。

#### Scenario: 响应结构

- **WHEN** 任一受限动作超限
- **THEN** 响应为 429，含 `too_many_requests` 与 `Retry-After`，不含用户输入内容

#### Scenario: 语音降级

- **WHEN** 语音回合因配额被拒
- **THEN** 客户端仍可发送文字并收到回应，控制与结束不受影响

### Requirement: 计数 MUST NOT 保存用户内容或长期标识

计数器 MUST 只保存动作类别、会话标识与窗口计数，MUST NOT 保存文本、音频、IP 或长期用户标识。计数在进程重启后清零 MUST 作为已知边界写明，MUST NOT 被描述为持久审计。

#### Scenario: 重启清零

- **WHEN** 进程重启
- **THEN** 上一进程的窗口计数不再生效，文档明确说明这是已知边界

#### Scenario: 无内容

- **WHEN** 查看任一计数
- **THEN** 只有动作、会话标识与次数，没有用户输入或音频
