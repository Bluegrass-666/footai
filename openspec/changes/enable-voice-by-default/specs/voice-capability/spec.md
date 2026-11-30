# Spec Delta

## REMOVED Requirements

### Requirement: 语音能力 MUST 由部署配置显式开启且默认关闭

**Reason**: 负责人决定把默认值翻转为开启（`VOICE_CAPABILITY` 未设置时按 `local` 处理），旧表述与新行为矛盾。

**Migration**: 需要回到仅文字时显式设置 `VOICE_CAPABILITY=off`；不需要回滚数据库，既有会话在下一次读取时按关闭语义呈现。

## ADDED Requirements

### Requirement: 语音能力 MUST 由部署配置决定，未设置时默认开启

语音能力 MUST 由 `VOICE_CAPABILITY=off|stub|local` 决定；未设置时 MUST 按 `local` 处理（2026-11-30 负责人决定，记录见 `operations/content-governance/voice-default-on-20261130.md`）。显式设为 `off` 时视为关闭：`text_only=false` MUST 返回 `409 capability_unavailable`，会话读取 MUST 一律按 `text_only=true` 呈现，合成链路 MUST 收不到任何请求。

#### Scenario: 未配置时的默认部署

- **WHEN** 未配置 `VOICE_CAPABILITY`
- **THEN** 会话读取返回 `voice_capability=local`，允许用户开启声音

#### Scenario: 显式关闭

- **WHEN** 设置 `VOICE_CAPABILITY=off`
- **THEN** 会话读取显示仅文字，设置 `text_only=false` 返回 409

#### Scenario: 能力关闭后读取

- **WHEN** 曾经开启过声音的会话在能力关闭后被读取
- **THEN** 返回 `text_only=true`，不返回任何音频资格
