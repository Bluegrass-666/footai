# require-session-header 验收交接

- 日期：2026-12-01
- 分支：`spec/security-drills`
- 变更：`openspec/changes/require-session-header/`（58 号 W2-B/C）

## 绑定口径

- 网关六个端点：`POST /end`、`POST /pause`、`POST /resume`、`PATCH /controls`、`PATCH /environment`、`GET /watch-sessions/{id}`。
  - 缺 `X-Watch-Session` → `400 session_required`；
  - 头与路径不一致 → `404 session_not_found`，不执行写入、不透露另一会话是否存在。
- 删除：`POST /v1/privacy/deletions` 要求请求头与请求体 `session_id` 一致；缺失 400，不一致 404，且不建立墓碑。
- 共享显示不因绑定被拒：结束、静音、切回个人显示仍可用；访客仍可删除自己的本场。

## 调用方清单

| 位置 | 改动 |
|---|---|
| 网关 `cmd/gateway` | 新增 `sessionBound`，六个处理器接入；单元测试覆盖缺头/不一致/一致 |
| 隐私服务 `cmd/privacy` | 删除处理器先查头、再比对体 |
| Flutter `main.dart` | 读取会话、控制、环境、暂停/恢复、结束、隐私删除六处补头 |
| 评测 runner | `session.end` / `session.get` / `controls.update` / `session.delete` 改用带头调用 |
| 服务间 | companion、tts、realtime 读取会话时补头；director 原本就传 |
| 场景脚本 | guest-session、idempotency、shared-display、observation-isolation、preference-save、cross-device-delete、deletion、rt3、relationship、guardrail、eligibility、drill-fact；两个 Python 手工检查脚本 |
| 契约 | OpenAPI 六路径 + 删除补 `SessionHeader` 与 400；版本 2.0.0 |

## 2.0.0 的含义

既有不带请求头的调用会被拒绝，属破坏性变更。仓库内调用方同批更新；预试点没有外部消费者，因此不保留兼容期。

## 验证记录

| 检查 | 结果 |
|---|---|
| `go test ./services/gateway/cmd/gateway/` | 通过 |
| 全部服务构建 | 通过 |
| `scenario-session-binding.ps1` | 13/13 |
| `run-evals.ps1` | 16/16 |
| `scenario-rt3.ps1` | 10/10 |
| `relationship-scenario -Case rs10` | 6/6 |
| `guardrail-scenario.ps1` | 12/12 |
| `eligibility-scenario.ps1` | 20/20 |
| `drill-fact-reverse.ps1` | 25/25 |
| `flutter analyze` | No issues found |
| `check-contracts.ps1` | 25/25，版本 2.0.0 |
| `acceptance -Stage D6` | 6/6 |
| `acceptance -Stage D7` | 15/15 |

环境说明：复跑 `drill-fact-reverse` 前清掉了 2 条遗留在合成夹具场次上的测试会话（外键阻止删除场次），属本机测试数据，不是代码改动。

## 回退方法

还原网关、隐私服务、客户端与脚本即可回到 1.20.0 的"路径即凭据"行为；回退后 D7 里的控制类调用仍可用，但绑定测试会失败。

## 未完成与不确定

- `GET /watch-sessions/{id}/snapshot` 未纳入绑定（本变更范围只含六个端点）；是否需要在 W3 一并处理，另行决定。
- 服务间调用仍走回环 HTTP，没有独立凭据；本次只保证用户侧凭据用法一致。
- 批量脚本改动只增加请求头参数；如在真实设备上发现漏改调用，按 D7 的失败项补。
