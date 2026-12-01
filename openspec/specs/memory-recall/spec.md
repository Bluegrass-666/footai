# memory-recall Specification

## Purpose

规定"保存过的内容什么时候可以被提起"：召回必须逐次通过四项资格，结果必须最小且可解释，暂停与删除必须当场生效，在途生成必须复核版本。它存在的理由是让连续性只来自用户许可过的内容，而不是来自服务对用户的观察。

## Requirements

### Requirement: 召回 MUST 逐次通过四项资格

每次把已保存对象放进生成上下文之前 MUST 同时满足：对象仍有效（未暂停、未删除、未到期、无撤回屏障）；对应许可仍生效；与当前任务有直接关系；用户本场未选择安静或缩小范围。四项之外还 MUST 保证表达不会制造压力、剧透、尴尬、依赖或对第三人的泄露。任一不满足即 MUST NOT 召回，且 MUST NOT 用"没有记忆"之外的提示暴露原因以外的内容。

#### Scenario: 从未保存的内容

- **WHEN** 用户从未保存过任何对象
- **THEN** 召回结果为空，本回合按无记忆作答

#### Scenario: 许可被撤回

- **WHEN** 对象仍在有效期内，但对应许可已被用户撤回
- **THEN** 该对象不出现在召回结果里

#### Scenario: 已保存且有效

- **WHEN** 一项表达偏好在有效期内，且本场用户提出了与之相关的问题
- **THEN** 召回结果包含该项，并带 `purpose` 与 `recalled_because`

#### Scenario: 与本场任务无关

- **WHEN** 用户保存过主队偏好，但本回合问的是与球队无关的规则问题
- **THEN** 本回合不召回该偏好

#### Scenario: 用户已选择安静

- **WHEN** 本场处于安静或低动态，且用户未主动提问
- **THEN** 不发起任何召回驱动的表达

### Requirement: 召回结果 MUST 最小且可解释

召回结果 MUST 只含对象标识、`kind`、`value`、`purpose`、`recalled_because`、到期与 `recall_version`。MUST NOT 含原始对话、完整提示、其它会话内容、情绪推断，也 MUST NOT 拼接成更细的画像。

#### Scenario: 结果字段

- **WHEN** 查询 `GET /v1/recall-context`
- **THEN** 每一项都含 `kind`、`value`、`purpose`、`recalled_because`、`recall_version`，且不含对话原文

#### Scenario: 跨会话内容不进入

- **WHEN** 同一主体在另一场会话里有其它对象
- **THEN** 当前会话的召回结果不包含它们

### Requirement: 暂停 MUST 立即阻断召回

对象被暂停后 MUST 在同一时刻起不再出现在召回结果中；恢复 MUST 由用户明确动作触发。暂停 MUST NOT 删除对象本身。

#### Scenario: 暂停后不再召回

- **WHEN** 用户暂停一项偏好后再次提问
- **THEN** 该偏好不出现在召回结果，界面不出现相关引用

#### Scenario: 恢复后按资格重新判断

- **WHEN** 用户恢复该偏好
- **THEN** 下一次召回重新按四项资格判定，不因为"曾经暂停"而跳过检查

### Requirement: 删除 MUST 立即阻断召回并优先于一切读取

对象删除 MUST 先写撤回屏障再标记删除；此后任何召回、生成或呈现路径 MUST NOT 引用它。删除处理期间召回 MUST 整体关闭并返回 `DELETE_IN_PROGRESS` 语义，而不是返回其余仍有效的对象。

#### Scenario: 删除后不再出现

- **WHEN** 用户删除一项对象并继续本场
- **THEN** 后续召回结果不再包含它，界面也不再引用

#### Scenario: 删除期间

- **WHEN** 删除请求进入处理中状态
- **THEN** 召回入口返回 `DELETE_IN_PROGRESS`，不返回任何对象

#### Scenario: 迟到写入

- **WHEN** 删除已完成，随后到达一个携带旧版本的写入
- **THEN** 该写入被拒绝，不产生新对象

### Requirement: 在途生成 MUST 复核召回版本

召回结果 MUST 携带 `recall_version`。companion MUST 在生成前与向用户呈现前各复核一次；版本变化、对象被暂停/删除或会话结束时 MUST 丢弃召回内容并按无记忆作答，MUST NOT 让迟到的引用出现在用户面前。

#### Scenario: 生成期间对象被删除

- **WHEN** 生成已经开始，期间用户删除了被引用的对象
- **THEN** 该回合丢弃召回内容，呈现无记忆版本，且不出现已删内容

#### Scenario: 呈现前版本变化

- **WHEN** 生成完成但呈现前召回版本已推进
- **THEN** 呈现层不复用旧结果

### Requirement: 召回 MUST 受会话范围与共享显示约束

召回 MUST 只使用当前会话所属主体、且该会话未结束、未删除。共享显示或共享可见性下 MUST NOT 召回私人内容，服务端直接拒绝而不是依赖前端隐藏。

#### Scenario: 结束本场后

- **WHEN** 用户结束本场
- **THEN** 本场不再产生任何召回驱动的表达

#### Scenario: 共享显示

- **WHEN** 会话切到共享显示
- **THEN** 召回入口返回 `MEMORY_SCOPE_DENIED` 语义，界面不展示任何已保存内容

#### Scenario: 共用设备新会话

- **WHEN** 另一匿名会话在同一设备打开
- **THEN** 新会话的召回结果为空，不读取旧会话的偏好或共同记录

### Requirement: 召回 MUST NOT 覆盖事实、用户观察与防剧透

召回 MUST 只影响表达方式与措辞，MUST NOT 改变事实状态、MUST NOT 把用户观察写入事实域、MUST NOT 在事实待确认时用旧内容填补结论。

#### Scenario: 事实待确认

- **WHEN** 比分仍待确认且有可召回的对象
- **THEN** 表达保持待确认语气，不用过去内容猜测结果

### Requirement: 到期且未复核的对象 MUST 不可召回

对象到期后 MUST 自动不可召回；用户未选择到期时间的对象 MUST 标记为需复核，MUST NOT 被当作永久有效。

#### Scenario: 到期

- **WHEN** 一项对象的到期时间已过
- **THEN** 召回结果不包含它，状态能力集同步减少

### Requirement: 用户 MUST 能看见并关闭一次召回

角色引用已保存内容时，用户 MUST 能当场看到"为什么提起"并能一键暂停该项。关闭 MUST 立即生效且 MUST NOT 通过追问或挽留解释。

#### Scenario: 关闭入口

- **WHEN** 角色引用了保存过的偏好
- **THEN** 界面给出该项的来源说明与关闭入口，关闭后同场不再出现

### Requirement: 召回版本 MUST 覆盖全部可召回对象与许可状态

`recall_version` MUST 在任一对象版本、暂停或删除状态、撤回屏障、以及影响召回资格的许可状态变化时改变。MUST NOT 只取最大对象版本，导致低版本对象被暂停或某项许可被撤回时版本保持不变。

#### Scenario: 暂停非最大版本偏好

- **WHEN** 用户有版本 3 与版本 2 两项偏好，暂停版本 2
- **THEN** 下一次召回返回的 `recall_version` 与暂停前不同

#### Scenario: 撤回许可

- **WHEN** 用户在生成期间撤回某一类召回许可
- **THEN** 呈现前复核发现版本变化，丢弃召回内容并按无记忆作答
