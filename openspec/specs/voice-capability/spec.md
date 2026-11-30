# voice-capability Specification

## Purpose
定义「这一版能不能出声」由谁决定、默认是什么、关掉之后已经开了声音的会话会怎样。它不定义合成怎么做，只定义能力的开关与失败方向。

## Requirements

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

### Requirement: 能力开启后用户 MAY 关闭仅文字，且每次切换推进控制版本

能力为 `stub` 或 `local` 时，用户 MAY 把 `text_only` 设为 `false`；切换 MUST 推进控制版本，在途生成、合成与播放 MUST 以版本变化失效。用户随时可以把 `text_only` 设回 `true`，效果与「静音」一致。

#### Scenario: 打开声音

- **WHEN** 能力开启，用户关闭仅文字
- **THEN** 控制版本推进，后续回合可按 `voice_optional` 合成

#### Scenario: 关回仅文字

- **WHEN** 用户把 `text_only` 设回 `true`
- **THEN** 在途音频失效，之后不再请求合成

### Requirement: 共享显示与停止优先 MUST 不受能力开关影响

即使能力开启，共享显示下 MUST 仍不出声，音频端点 MUST 返回 `403`；停止、静音、结束本场 MUST 仍先本地生效。

#### Scenario: 能力开启时的共享显示

- **WHEN** 能力为 `local` 且会话处于共享显示
- **THEN** 读取音频返回 403，界面不出声

### Requirement: 回退 MUST 只需关闭能力且不删数据

回退 MUST 通过把 `VOICE_CAPABILITY` 设为 `off` 完成，MUST NOT 需要回滚数据库或删除会话；既有会话在下一次读取时按关闭语义呈现。

#### Scenario: 紧急回退

- **WHEN** 运维把能力设为 off
- **THEN** 新请求全部 409，既有会话读取为仅文字，无需迁移
