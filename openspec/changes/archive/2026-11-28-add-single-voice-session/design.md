# Design

## Context

见 `proposal.md`。当前 `services/tts` 只有一个实例、一个引擎工作位；2 路并发复测已经证明会互相抢合成。MVP 部署是单 Pod、单 tts 进程，所以租约可以只驻内存。

## Goals / Non-Goals

**Goals:**

- 部署级单路：一个会话出声，其他会话本轮仅文字，且文字与输入不受影响。
- 换人不需要重启：停止请求 15 秒后租约自动过期。
- 准入拒绝不触发失败计数与冷却。

**Non-Goals:**

- 多 tts 实例的共享租约（需要 Redis/DB；MVP 单实例）。
- 排队等待：第二个会话不等，直接文字。
- 按用户优先级或时长分配。
- 改合成资格、超时、拆句与音频存储。

## Decisions

### 1. 租约放在 tts 进程内

`Server` 增加 `leaseSession string`、`leaseUntil time.Time`，在资格检查之后、队列之前判定。第一个会话设置 15 秒；同一会话每次请求刷新；其他会话返回 `409 voice_in_use`。放在 tts 而不是 gateway/companion，因为 tts 是唯一会占用引擎的入口，拒绝前不建任务、不占队列。

替代方案：gateway 限制 `text_only` 开关（用户离开后租约难释放）；companion 全局互斥（会让第二个会话等待而不是仅文字）；Redis 租约（MVP 单实例不需要）。

### 2. 15 秒 TTL，不提供显式释放

用户停止播放时没有回调告诉 tts；用短 TTL 让下一个人自动接管。15 秒比一轮多段合成的总时长长，也比 30 秒冷却短。代价是第一个人停止后，第二个人最多等 15 秒。

### 3. 新错误码 `voice_in_use`

与 `speech_not_eligible`（资格不符）区分：资格没问题，只是当前有人占用。ttsclient 增加 `ErrVoiceInUse`；companion 遇到它直接结束本回合的合成循环，不重试、不计数、不进冷却，并发 `session.degraded`（`capability=text_only`，`reason=voice_in_use`）。

### 4. 用户端只加状态行

`AskPanel` 收到 `session.degraded` 且原因为 `voice_in_use` 时，把状态行设为「另一位正在使用声音，本句只有文字」。不弹窗、不改变正文、不影响输入。事件流遇到该原因也按「本轮没有声音」收尾，不再等 10 秒。

## Risks / Trade-offs

- [tts 多实例时租约失效] → MVP 明确单实例；扩容前改用共享租约。
- [停止后 15 秒内换人会被拒] → 状态行说明；可接受。
- [同一会话长期占用] → 只有持续请求才刷新；停止即最多 15 秒后释放。
- [误判 voice_in_use 为失败] → 单测覆盖 companion 不计数、不冷却。
- [用户看不到原因] → 状态行文案；不做弹窗。

## Migration Plan

无数据库迁移；重启 tts 即清空租约。回退只需移除租约判定与错误码映射。
