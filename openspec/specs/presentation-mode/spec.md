# presentation-mode Specification

## Purpose

定义"用户看到的呈现方式"这一个概念：四种模式、默认值、它如何派生出舞台可见性与本场三个开关，以及它不改变什么。它存在的理由是让界面上只有一个模式词，避免多套开关互相矛盾。

## Requirements

### Requirement: 呈现模式 MUST 是唯一的用户可见模式词

呈现模式 MUST 取 `text_first`、`quiet`、`compact`、`stage` 之一，默认 `quiet`。界面上 MUST NOT 同时把舞台可见性三档与本场三个开关作为独立选项呈现给用户；它们 MUST 由模式派生。

#### Scenario: 默认进入

- **WHEN** 用户进入本场房间
- **THEN** 模式为 `quiet`，界面只显示模式选择，不显示单独的"隐藏/静态/紧凑"或"低动态"开关

#### Scenario: 非法模式

- **WHEN** 客户端收到四种之外的模式值
- **THEN** 按 `text_first` 处理，并在界面说明当前为文字优先

### Requirement: 模式 MUST 派生既有控制字段

每种模式 MUST 映射到舞台可见性、`quiet`、`low_motion`（`text_only` 不参与模式派生，声音是独立选择）：

| 模式 | 舞台可见性 | `quiet` | `low_motion` |
|---|---|---|---|
| `text_first` | `hidden` | true | true |
| `quiet` | `static` | true | 保持用户当前值不变 |
| `compact` | `compact` | false | false |
| `stage` | `compact`（完整舞台未开放） | false | false |

#### Scenario: 文字优先

- **WHEN** 用户选择 `text_first`
- **THEN** 舞台为 `hidden`，本场安静且低动态，事实与文字完整

#### Scenario: 紧凑

- **WHEN** 用户从 `quiet` 切到 `compact`
- **THEN** 舞台为 `compact`，本场解除安静与低动态

#### Scenario: 舞台模式暂等紧凑

- **WHEN** 用户选择 `stage`
- **THEN** 实际呈现等同 `compact`，界面说明更丰富的表现后续版本出现

### Requirement: 模式切换 MUST NOT 改变事实、控制权限与语音许可

切换模式 MUST NOT 修改事实快照、控制版本语义、删除权限、会话状态或语音开关；MUST NOT 因模式变化重新请求麦克风或自动播放声音。

#### Scenario: 切模式不改事实

- **WHEN** 用户在四个模式之间切换
- **THEN** 比分、事实状态、控制版本与语音许可保持不变

#### Scenario: 切模式不触发权限

- **WHEN** 用户切换到任意模式
- **THEN** 不出现任何权限弹窗，也不产生音频请求

### Requirement: 防剧透档位 MUST 可见且可改

进房后 MUST 能看到当前防剧透档位（默认 `strict`）并可切换到其余两档；切换 MUST 走既有控制端点并带版本，MUST NOT 新增端点。

#### Scenario: 查看与切换档位

- **WHEN** 用户打开本场控制面
- **THEN** 看到当前档位；切换后事实呈现与舞台按新档位收缩或放开

#### Scenario: 档位切换冲突

- **WHEN** 控制版本已被其它操作推进
- **THEN** 重新读取服务端状态并说明已更新的结果，不本地强行覆盖
