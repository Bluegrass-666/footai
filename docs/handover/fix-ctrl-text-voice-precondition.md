# fix-ctrl-text-voice-precondition 验收交接

- 日期：2026-12-01
- 分支：`spec/security-drills`
- 变更：`openspec/changes/fix-ctrl-text-voice-precondition/`

## 问题与根因

`CTRL-TEXT-001` 断言"语音能力不存在时，关闭仅文字返回 `409 capability_unavailable`"。评测运行器没有固定 `VOICE_CAPABILITY`，被测进程继承默认值；2026-11-30 起默认是 `local`，于是关闭仅文字成功（200），用例失败。用例断言没有错，缺的是运行时的前置条件。

## 修复

- `scripts/run-evals.ps1` 在启动四个被测进程前保存 `VOICE_CAPABILITY` 并设为 `off`，启动后恢复原值（未设置时删除）。
- 固定值为 `off`：它是 `capability_unavailable` 的唯一触发值；`stub` 与 `local` 都会让关闭仅文字成功。
- 未改用例、未改产品默认值、未改服务代码。

## 验证记录

| 检查 | 结果 |
|---|---|
| `run-evals.ps1` | 16/16 通过，`blocked=false` |
| `acceptance.ps1 -Stage D7` | 15 通过 / 0 失败，结论：通过 |

## 覆盖缺口（如实记录）

评测层从此不覆盖"语音能力开启时，关闭仅文字返回 200"的路径。该路径由 CP3/CP6 的语音与投递场景覆盖；若未来要在评测层覆盖，应立新用例并显式固定所需能力，不在本单追加。

## 回退方法

还原 `scripts/run-evals.ps1` 即可。回退后 `CTRL-TEXT-001` 会重新失败，D7 重新阻断；产品行为不变。
