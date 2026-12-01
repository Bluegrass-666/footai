# Design

## Context

- `store.UpdateControls` 只在 `s.cfg.VoiceCapability == VoiceCapabilityOff` 时返回 `ErrCapabilityUnavailable`；其它取值一律允许关闭仅文字。
- 网关在 `VOICE_CAPABILITY` 未设置时回退到 `local`（2026-11-30 决定，记录在 `operations/content-governance/voice-default-on-20261130.md`）。
- `run-evals.ps1` 已经显式固定 `FEATURE_STABLE_IDENTITY`、`FEATURE_RELATIONSHIP_MEMORY` 与 `COMPANION_LLM_MODE=stub`，并在子进程启动后立即恢复调用方环境；环境在进程启动时被继承。
- `CTRL-TEXT-001` 的 `trace` 指向 44 号 §5.2，风险是"能力不存在时不假装支持"。

## Goals / Non-Goals

**Goals:**

- 让这条用例真正测到"能力关闭"路径，并且不受代码或本机默认值影响。
- 运行结束后不留下被改写的环境变量。

**Non-Goals:**

- 不改变 `CTRL-TEXT-001` 的断言、标题、风险级别或退役条件。
- 不改变语音默认值，不改服务代码或契约。
- 不新增"语音开启时关闭仅文字返回 200"的评测用例（属新用例，需单独立项）。

## Decisions

### 1. 由运行器固定能力，而不是改用例

用例断言的是"能力不存在时的行为"，这个前置条件必须由运行器负责。把期望改成 200 会把用例绑死在当前默认值上，默认值一变就再次失真，而且失去"不假装支持"这条覆盖。

备选：给用例加 `env` 字段由 runner 按用例切换——需要改 Schema、runner 与校验器，超出本单；且同一批进程无法按用例切换环境。

备选：把产品默认值改回 `off`——与 2026-11-30 的决定冲突，属于产品决策，不是测试修复。

### 2. 固定为 `off`

`off` 是 `capability_unavailable` 的唯一触发值；`stub` 与 `local` 都会让关闭仅文字成功。选择 `off` 与用例意图一一对应。

### 3. 与既有开关同一段保存/恢复

在 `run-evals.ps1` 设置 `FEATURE_*` 与 `COMPANION_LLM_MODE` 的同一段里：

```powershell
$oldVoice = $env:VOICE_CAPABILITY
$env:VOICE_CAPABILITY = 'off'
...启动四个进程...
if ($null -eq $oldVoice) { Remove-Item Env:VOICE_CAPABILITY -ErrorAction SilentlyContinue }
else { $env:VOICE_CAPABILITY = $oldVoice }
```

子进程在 `Start-Process` 时继承环境；恢复放在启动之后、与既有开关完全同构。

## Risks / Trade-offs

- **评测层不再覆盖语音开启路径** → 如实写进交接；语音路径由 CP3/CP6 场景覆盖，未来的 media 用例若需要开启能力，应在该用例的立项里明确固定值。
- **默认值再次变化** → 规格要求"默认值变化不改变既有用例结论"，运行器固定后不会再误报。
- **环境恢复遗漏** → 与既有开关同一段恢复；运行前后对比环境可验证。

## Migration Plan

无迁移。回滚是还原 `scripts/run-evals.ps1`；回滚后 `CTRL-TEXT-001` 会重新失败，D7 重新阻断。

## Open Questions

无。
