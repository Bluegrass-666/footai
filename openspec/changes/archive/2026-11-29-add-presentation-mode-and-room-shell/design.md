# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- `lib/main.dart` 1392 行，`RoomPage` 里混着事实头、控制开关、舞台、语音、文字面板；导航是 `Navigator.push` + `MaterialPageRoute`。
- 本场控制走 `PATCH /v1/watch-sessions/{id}/controls`，服务端**已支持** `quiet`、`text_only`、`low_motion`、`spoiler_mode` 与 `expected_version`（`main.go:312`）。客户端没有 `spoiler_mode` 的 UI。
- 舞台 `lib/stage/*`（52 号）：三档可见性、`StageController`、占位组件、计划与降级。
- 会话模型 `SessionInfo` 已有 `spoilerMode`、`quiet`、`textOnly`、`lowMotion`、`controlVersion`。
- 53 号施工设计已定：增量 + 按需分层、一套四模式、只做 Web、四格浏览器矩阵。

## Goals / Non-Goals

**Goals:**

- 界面上只有"呈现模式"一个模式词，其余三档与开关由它派生。
- 防剧透档位可见可改，不改任何端点。
- 房间页面的骨架先立起来：事实头 / 控制面 / 模式选择三块，后续轮次往里填。

**Non-Goals:**

- 实时轮询与版本收敛（CP6b）。
- 舞台与音频的分步入口（CP6c）。
- 语义树、字号缩放与浏览器矩阵（CP6d）。
- 完整舞台（52 附录 A 已定不开放）。

## Decisions

### D1 模式是客户端概念，不进合同

`presentation_mode` 只存在于 Dart 与文档；网络层仍发 `quiet` / `low_motion` / 舞台可见性三样。

- 备选：在服务端加一个 `presentation_mode` 字段。否——它完全是四个既有字段的函数，加字段等于让服务端也维护一份派生表，两边迟早不一致。
- 代价：模式本身不跨设备同步；换设备后按默认 `quiet` 起。

### D2 派生表写成单一纯函数并表驱动测试

`PresentationMode.derive()` 返回 `(stageVisibility, quiet, lowMotion?)`；`lowMotion` 为 `null` 表示"不改用户当前值"。

- 备选：让模式直接写三个字段（包括覆盖 low_motion）。否——`quiet` 模式下把用户原本关掉的低动态强行打开，是无缘无故改变用户设置。
- 代价：派生表不是完全总函数（有一格是"保持原值"），需要在类型上表达清楚（用 `bool?`）。

### D3 默认模式 `quiet`，与现有会话默认一致

新建会话本来就是 `mode: 'quiet'`（`quiet: true`）。默认模式取 `quiet` 不会改变任何现有默认值。

- 备选：默认 `text_first`。否——53 §3 的默认是"事实、输入、控制"，不是"不显示角色"；`text_first` 是用户主动选择的弱化模式。
- 代价：首次进入舞台是 `static`（52 的默认），与 52 保持一致。

### D4 切模式走两次写：控制 + 舞台

切模式时客户端同时发 `PATCH /controls`（quiet/low_motion）与舞台可见性写入。两者都带版本；任一失败则保持当前模式并给一句中性说明，重读服务端状态后再允许重试。

- 备选：合成一个端点。否——两个对象分属 gateway 与 director，合并写入会引入跨服务事务，正是 52/51 反复避免的。
- 代价：中间态最多持续一个往返；界面以"目标模式"为乐观值，失败回滚。

### D5 房间壳只做布局，不做逻辑

`match_room/` 里的组件只接收数据与回调，不自己发请求；请求仍在 `RoomPage` 的既有方法上。这样 CP6b/CP6c 往里加能力时，改动集中在数据层。

- 备选：把状态管理库引入。否——本轮不引入新依赖；现有 `setState` 够用，规模也撑得住。
- 代价：`RoomPage` 仍然偏大，但每轮都有明确的切分点。

## Risks / Trade-offs

- **两套开关短暂并存**：CP6a 之后旧开关必须从界面移除，否则用户看到两套。任务里列为显式检查项。
- **两次写失败**：控制写成功、舞台写失败 → 出现"模式是文字优先但舞台仍在"。处置：失败即回滚到原模式并重读，w3 断言。
- **`stage` 模式名不副实**：用户选"舞台"却得到紧凑档。界面必须说明；否则是欺骗性命名。
- **`low_motion` 保持语义**：`bool?` 的空值含义要写进注释，否则后续容易误判为 false。

## Migration Plan

1. 新建 `lib/presentation/presentation_mode.dart` 与 `lib/match_room/*`，不改旧逻辑。
2. `RoomPage` 改用新组件；旧开关（安静/低动态/仅文字/舞台三档）从界面移除。
3. 防剧透档位加入控制面。
4. `web-scenario.ps1` 的 w1–w5；`acceptance -Stage CP6a`。
5. 回退：把 `RoomPage` 切回旧组件即可；新模式是纯客户端派生，不涉及数据迁移。

## Open Questions

- `stage` 模式在完整舞台开放后是否改名，留待 52 的门开启时决定。
- 模式是否记住本场偏好（跨场保存需许可卡），本轮不做。
