# Proposal

## Why

53 号要求"任何设备上都能在不加载舞台、不听声音、不授麦克风的情况下完成看事实、提问、切保护、静音、结束"，但客户端现在是 **1392 行单文件 + 三套并存的开关**：舞台可见性三档（52 号）、本场三个开关（安静/仅文字/低动态），而**防剧透档位在界面上根本没有入口**——会话模型里有 `spoiler_mode`，用户看不到也改不了。这四个概念互相重叠却不一致，迟早出现"模式是紧凑、可见性是隐藏"这种对不上的状态。

## What Changes

- 引入**呈现模式** `presentation_mode` 作为唯一的用户可见模式词，取 `text_first`、`quiet`、`compact`、`stage` 四种；**默认 `quiet`**。
- 模式是**派生**的源头：每种模式映射到舞台可见性、`quiet`、`low_motion` 三个既有控制字段；界面上不再单独出现这三个开关，`stage_visibility` 降为派生结果。
- **防剧透档位第一次有界面入口**：进房即可看到当前档位（默认 `strict`）并切换。`PATCH /v1/watch-sessions/{id}/controls` 已支持 `spoiler_mode`，**不需要新增端点**。
- 房间页拆出 `lib/match_room/`：事实头（双方、比分或"暂不可确认"、时间、状态）、常驻控制面（保护档、静音、结束）、模式选择。`main.dart` 只保留壳与导航。
- 切模式 MUST NOT 改变事实、控制版本语义、删除权限或语音许可；它只改变呈现。
- `stage` 模式本轮等同 `compact`：52 号附录 A 已定完整舞台不开放，界面注明"更丰富的表现后续版本出现"。

## Capabilities

### New Capabilities

- `presentation-mode`: 定义四种呈现模式、默认值、到既有控制字段的派生表、切换的边界（不改事实与控制权限），以及模式在界面上的唯一入口地位。

### Modified Capabilities

- `stage-visibility`: 「可见性 MUST 只有三档且默认最保守」改为"可见性由呈现模式派生"，用户不再直接选择三档；原有四个场景保留并改写为按模式验证。

## Impact

- **用户端**：新建 `lib/match_room/{room_shell,fact_header,control_surface,presentation_picker}.dart`、`lib/presentation/presentation_mode.dart`；`lib/main.dart` 房间页改为委托；`lib/profile_page.dart` 不动。
- **服务**：只改 gateway 的共享显示白名单投影，补回 `spoiler_mode` 一个既有字段（否则投屏时客户端回落到 `strict`、显示错档位）；无新端点、无迁移。`PATCH /controls` 已支持 `quiet`、`text_only`、`low_motion`、`spoiler_mode` 与版本校验。
- **合同**：无新增路径与字段；`PresentMode` 只在客户端与文档层定义。共享投影补的是既有字段，未改 OpenAPI 的 `Session` schema。
- **门禁与证据**：新增 `scripts/web-scenario.ps1 -Case w1..w5`；`acceptance.ps1 -Stage CP6a`；报告与交接卡。
- **不影响**：事实账本、召回与许可、表演计划、风险动作、语音与播放。
