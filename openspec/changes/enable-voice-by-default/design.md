# Design

## Context

- 能力开关只在一处解析：`services/gateway/cmd/gateway/main.go`，未设置时回落 `store.VoiceCapabilityOff`。
- 规格 `voice-capability` 第一条 Requirement 写死「默认关闭」，所以改默认必须同时改规格。
- 回退路径已存在：显式 `off`。

## Goals / Non-Goals

**Goals:** 默认部署就能开声；回退只需一个环境变量；决定可追溯。

**Non-Goals:** 不改合成链路、不改客户端、不动任何 `FEATURE_*`、不解决授权与延迟问题。

## Decisions

**D1：只改 gateway 的空值回落，不改枚举、不改客户端。** 开关的唯一权威在 gateway，客户端读会话字段，不需要感知默认值。

**D2：默认用 `local` 而不是 `stub`。** `stub` 是占位实现，开给用户没有意义。

**D3：风险与豁免写进决定记录，不写进代码注释之外的文档。** 注释只留一句指向记录文件，避免两处说法漂移。

## Risks / Trade-offs

- 默认开启后，TTS 服务不在跑时用户点「开启声音」会失败。走既有降级：说明原因、文字照常，不静默假成功。
- 参考音仍无书面授权。默认值变了不等于授权补齐，对外使用前仍须换音色。
