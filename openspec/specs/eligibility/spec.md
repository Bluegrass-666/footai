# eligibility Specification

## Purpose

定义"这句话现在能不能说"的判定：把已确认事实、会话控制与用户显式观察合成为可审查的动作决定，并留下不可变的判定记录，使"为什么当时没说"可以被复查。

## Requirements

### Requirement: 判定 MUST 只使用受控输入

资格判定 MUST 只读取事实状态与版本、事件比赛时间、会话防剧透档位、会话控制版本、用户显式观察、来源健康与时序预算。设备行为、网络抖动、前后台状态或其它会话的数据 MUST NOT 参与判定。

#### Scenario: 输入含未授权信号

- **WHEN** 判定调用携带设备行为或其它会话的数据
- **THEN** 这些字段 MUST 被忽略，判定结果与不含它们时一致

#### Scenario: 输入缺字段

- **WHEN** 缺少会话控制版本或事实版本
- **THEN** 判定返回 `hold`，并记录缺失项，不得按默认值放行

### Requirement: 未确认的事实 MUST NOT 被表达

事实状态为 `waiting`、`conflicted` 或 `retracted` 时，判定 MUST 输出 `hold` 或 `cancel`，MUST NOT 输出 `deliver`。候选与冲突成员 MUST NOT 进入任何可表达结果。

#### Scenario: 事实未确认

- **WHEN** 关键事件处于等待确认
- **THEN** 判定为 `hold`，记录原因 `fact_not_confirmed`

#### Scenario: 事实已撤回

- **WHEN** 决定送达时事实已被撤回
- **THEN** 判定为 `cancel`，旧表达不得先于撤销抵达

### Requirement: 未知 MUST 视为未满足

当系统无法判断用户是否已看到该事件时，判定 MUST 输出 `hold` 或 `need_user_confirmation`，MUST NOT 输出 `deliver`。保守是所有不确定分支的默认值。

#### Scenario: 观看前沿未知

- **WHEN** 本会话没有任何显式观察且档位为 `strict`
- **THEN** 关键事件判定为 `need_user_confirmation`，只提供不剧透入口

#### Scenario: 来源时间缺失

- **WHEN** 事件缺少可信比赛时间
- **THEN** 判定为 `hold`，记录原因 `time_unknown`

### Requirement: 用户控制 MUST 优先于表达交付

删除、结束本场、静音 MUST 取消本会话所有排队表达；切到更保守档位 MUST 让尚未交付的关键表达失效。控制优先级 MUST 在每次判定时重新读取最新控制版本。

#### Scenario: 结束后判定

- **WHEN** 会话已结束，仍有表达请求进入判定
- **THEN** 判定为 `cancel`，且不写任何待交付动作

#### Scenario: 切回严格保护

- **WHEN** 会话从 `balanced` 切到 `strict`，队列中还需判定的关键事件存在
- **THEN** 按新档位重新判定，不得沿用旧结论

### Requirement: 表达 MUST 有可过期的时效

超过时效预算的表达 MUST 输出 `silent`；控制类动作（静音、结束、档位切换）MUST NOT 被时效丢弃，必须成功或明确失败。

#### Scenario: 关键事实过期

- **WHEN** 已确认关键事件超过时效窗口仍未交付
- **THEN** 判定为 `silent`，保留在用户主动查看的时间线中

#### Scenario: 控制动作不丢

- **WHEN** 静音请求到达时判定队列拥堵
- **THEN** 控制动作仍然生效，不得以超时为由静默丢弃

### Requirement: 每次判定 MUST 留下不可变记录

每次判定 MUST 写入一条不可变摘要，包含使用的事实版本、控制版本、档位、窗口来源、判定结果与过期时刻。记录 MUST NOT 包含用户观察原文或可重建观看进度的细粒度轨迹。

#### Scenario: 记录可解释

- **WHEN** 事后追问"为什么当时没说"
- **THEN** 能从记录中读出事实版本、控制版本、档位与判定原因

#### Scenario: 记录不含观察原文

- **WHEN** 提交含文本的观察后触发判定
- **THEN** 记录中只保留观察是否影响了前沿，不含原文

### Requirement: 主动提醒 MUST 有会话级授权

资格判定 MUST 把 `allow_proactive` 作为受控输入；为 false 时 MUST 输出 `hold`，MUST NOT 产生投递。授权变化 MUST 推进控制版本，判定 MUST 重新读取最新值；MUST NOT 用默认值或其它会话的授权放行。

#### Scenario: 未授权判定

- **WHEN** 会话 `allow_proactive=false` 且存在已确认进球
- **THEN** 判定为 `hold`，原因记录 `proactive_not_allowed`

#### Scenario: 授权关闭后排队动作

- **WHEN** 用户在提醒排队期间关闭授权
- **THEN** 控制版本推进，排队动作在送达前核对时取消
