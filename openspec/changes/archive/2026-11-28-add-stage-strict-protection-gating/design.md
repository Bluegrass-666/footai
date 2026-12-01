# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- `stage.Control` 目前有 `ControlVersion`、`Ended`、`Quiet`、`TextOnly`、`LowMotion`、`Visibility`；**没有防剧透档位，也没有用户观察信号**。
- `app.watch_sessions.spoiler_mode` 取 `strict/balanced/fast`，默认 `strict`。
- `source.LatestObservationAt(sessionID, watchSession)` 已存在，供 eligibility 使用；观察只让前沿单向前移，不写事实。
- 52 号 §4.2 的映射表：严格保护 → `quiet`；用户说"我看到了" → `user_turn` 或 `awaiting`。

## Goals / Non-Goals

**Goals:**

- 严格保护成为舞台的硬门：不受事实状态影响，一律 `quiet`。
- 用户观察把状态推到 `user_turn`，且不改变事实。

**Non-Goals:**

- 不改动作目录、计划、降级、资产。
- 不做观察内容的理解（只判断"有没有刚说过"）。

## Decisions

### D1 观察窗口用固定常量，不猜内容

取最近一次显式观察的时间，若在 `ObservationWindow`（60 秒）内则视为 `user_turn`。只看时间戳，不读观察文本。

- 备选：读取观察文本判断是否与当前回合相关。否——那是内容理解，属于另一层的语义判定，首轮不做。
- 代价：用户说完 60 秒后舞台就回到基线；对"用户刚说看到什么"这个瞬时状态足够。

### D2 严格保护优先于用户观察

优先级：结束 → 严格保护 → 安静/仅文字/低动态/隐藏 → 用户观察/输入 → 待确认 → 基线。严格保护下即使刚有观察也停在 `quiet`。

- 备选：让用户观察压过严格保护。否——防剧透是用户先做出的更强约束。
- 代价：严格保护下舞台几乎恒为 `quiet`；这是设计意图。

### D3 防剧透档位从会话行读，不另建字段

`sessionRow` 已有查询；增加 `spoiler_mode` 一列读取即可。

- 备选：由 gateway 推送档位变化。否——推送属 55 号；按请求读会话行已足够。

## Risks / Trade-offs

- **默认就是 strict，舞台可能一直 quiet** → 这正是 52 号"严格防剧透为默认"的体现；用户主动放宽后舞台才有动作。验收时要确认这不是 bug。
- **观察窗口误判** → 只看时间不读内容，宁可把状态推到 `user_turn`（更安静），不会更吵。
- **档位读取增加一次查询** → 已合并进既有会话行查询，无额外往返。

## Migration Plan

1. 合同无变化（`StageConfig.state` 已是枚举）。
2. `Control` 增两字段；`store` 读 `spoiler_mode`；`http` 调 `LatestObservationAt`。
3. `st21`、`st22` 两条场景。
4. 回退：两字段恒为假即回到本轮之前的行为。

## Open Questions

- 观察窗口 60 秒是否合适，可在实现后按真实使用调整；不影响合同。
