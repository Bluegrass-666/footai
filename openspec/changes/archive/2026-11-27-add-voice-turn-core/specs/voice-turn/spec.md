# Spec Delta

## Purpose

定义语音输入作为"一次用户主动发起、可随时停止的短回合"的边界：什么时候可以接收声音、什么音频可以被接收、什么时候形成一个回合、转写在何种状态下可以被采用，以及任何失败时如何回到完整的文字路径。

## ADDED Requirements

### Requirement: 未主动开始的会话 MUST NOT 接收任何音频

在用户明确发起之前，客户端 MUST NOT 请求麦克风、MUST NOT 产生上传凭据，服务端 MUST NOT 存在该会话的语音回合。浏览器已获得麦克风许可不构成持续收集的同意。

#### Scenario: 只打开页面
- **WHEN** 用户进入房间页且不点击语音入口
- **THEN** 不出现任何 `/v1/voice-turns` 请求，且该会话不存在语音回合记录

#### Scenario: 上次会话用过语音
- **WHEN** 用户在本场之前用过语音，然后进入新的一场
- **THEN** 新场次的语音入口处于未开始状态，不自动恢复采集

### Requirement: 语音回合 MUST 绑定一个处于活动状态的本场会话

创建回合 MUST 校验所属 `session_id` 存在且本场状态为 `active`；本场已结束或被删除时 MUST 拒绝创建。

#### Scenario: 场次已结束
- **WHEN** 客户端对一个已结束的本场创建语音回合
- **THEN** 服务端返回 `409 session_not_active`，且不产生回合记录

#### Scenario: 场次不存在
- **WHEN** 客户端用一个不存在的 `session_id` 创建语音回合
- **THEN** 服务端返回 `404 session_not_found`

### Requirement: 创建回合 MUST NOT 等于开始接收

创建回合只返回短期协商结果（音频合同、上限与过期时刻）。只有用户明确进入"正在接收"后，服务端 MUST 才接收音频分段；此前收到的分段 MUST 被拒绝且不入库。

#### Scenario: 未开始就上传
- **WHEN** 客户端在回合仍为 `created` 时上传一段音频
- **THEN** 服务端返回 `409 VOICE_TURN_NOT_ACTIVE`，且该回合没有任何分段记录

### Requirement: 音频分段 MUST 按回合内递增序号接收

分段序号 MUST 在回合内严格递增；跳号 MUST 被拒绝并提示不完整，MUST NOT 由服务端补齐或拼接。重复的同一分段 SHALL 视为幂等确认，MUST NOT 重复推进序号。

#### Scenario: 序号跳号
- **WHEN** 服务端已接收序号 3，客户端上传序号 7
- **THEN** 服务端返回 `409 SEGMENT_OUT_OF_ORDER`，不写入该分段

#### Scenario: 重复分段
- **WHEN** 客户端重发已接收的序号 2
- **THEN** 服务端返回成功且 `last_sequence` 保持不变

### Requirement: 取消 MUST 立即生效并阻断在途与迟到内容

用户取消后，服务端 MUST 立即把回合置为终态、清理该回合的分段，并拒绝之后的任何分段与封口结果；识别结果晚到时 MUST 被丢弃，MUST NOT 覆盖取消后的状态。

#### Scenario: 取消后仍在上传
- **WHEN** 用户取消后客户端继续发送分段
- **THEN** 服务端返回 `409 VOICE_TURN_CANCELLED`，且该回合没有分段残留

#### Scenario: 识别期间被取消
- **WHEN** 封口后识别尚未结束时用户取消
- **THEN** 回合最终状态为 `cancelled`，不产生可采用的文字

### Requirement: 本场结束 MUST 使在途语音回合失效

本场会话结束或被删除时，该会话下所有未终止的语音回合 MUST 失效，之后到达的分段 MUST 被拒绝。

#### Scenario: 结束本场时有迟到帧
- **WHEN** 用户在仍有在途分段的回合中结束本场，随后有分段到达
- **THEN** 服务端拒绝该分段，回合不可恢复

### Requirement: 转写候选 MUST 区分最终与不确定

封口后的结果 MUST 标记为 `review`、`uncertain` 或 `failed` 之一。只有 `review` 的结果带可编辑文字；`uncertain` MUST NOT 自动发送、MUST NOT 写入记忆，且用户 MUST 可以重说、编辑或改用文字。

#### Scenario: 低可信转写
- **WHEN** 识别结果不确定且用户不做任何确认
- **THEN** 不产生发送动作，也不保存为长期资料

### Requirement: 语音链路 MUST NOT 持久化原始音频与转写文本

服务端 MUST NOT 保存音频字节，MUST NOT 保存转写文本；只允许保存回合状态与分段技术摘要（序号、偏移、时长、格式版本），且这些摘要 MUST 在回合终止后被清理。

#### Scenario: 查询回合状态
- **WHEN** 客户端读取回合当前状态
- **THEN** 响应不含原始音频字段，也不含转写文本

### Requirement: 重复操作 SHALL 返回首次结果

同一会话同一 `operation_id` 重复创建 MUST 返回同一回合；重复封口与重复取消 MUST 返回首次的结论，不得产生额外回合或额外清理。

#### Scenario: 重复创建
- **WHEN** 客户端用同一个 `operation_id` 连续创建两次
- **THEN** 两次返回同一个 `turn_id`

### Requirement: 桩结果 MUST 可被识别为桩

在识别供应商未确定期间，系统 MUST 通过桩返回结果，并在响应中明确标记来源为桩；桩的行为 MUST 由服务端配置决定，MUST NOT 由客户端请求参数指定。

#### Scenario: 客户端要求成功
- **WHEN** 客户端在请求中试图指定识别模式或要求成功
- **THEN** 服务端忽略该意图，结果仍由服务端配置决定并标记为桩

### Requirement: 语音不可用时 MUST 保留完整文字路径

设备不可用、许可被拒、识别失败、格式不符或服务不可达时，系统 MUST 给出可理解的原因，并 MUST 保持文字输入、结束本场与退出可用。

#### Scenario: 语音服务不可达
- **WHEN** 用户点击语音入口但服务不可用
- **THEN** 界面说明当前不可用，文字输入与结束本场仍然可用
