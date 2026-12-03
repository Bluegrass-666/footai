# C-TIMELINE-1 交付记录（2026-12-03）

任务契约：`docs/tasks/2026-12-03-client-timeline-ui.md`。

## 变更摘要

- 本场事实区新增折叠入口「查看本场发生了什么」，用户主动点击才请求 `GET /v1/matches/{id}/timeline`。
- 事件按比赛分钟升序展示（空分钟最后，同分钟按账本位置）；顶部只显示当前比分，**不渲染逐事件 `score_after`**（旧数据位置顺序会让比分显示倒退）。
- 状态用文字：已确认 / 已更正 / 已撤回；待确认只列槽位名与原因。
- 未知 `kind` 中性显示为「事件」，为后续卡牌、换人、判罚槽位预留扩展，不猜测语义。
- 共享显示模式不提供入口；结束本场后仍可查看公开事件线。
- 请求失败显示「事件暂时不可用」+ 重试，不缓存旧数据；收起后忽略迟到响应。

## 文件清单

| 类型 | 路径 |
|---|---|
| 模型/排序 | `apps/companion_client/lib/match_room/timeline_models.dart` |
| 只读客户端 | `apps/companion_client/lib/match_room/timeline_api.dart` |
| 面板 | `apps/companion_client/lib/match_room/timeline_panel.dart` |
| 插入点 | `apps/companion_client/lib/main.dart`（比赛事实区） |
| 测试 | `test/timeline_models_test.dart`、`test/timeline_panel_test.dart`、`test/keyboard_test.dart`（焦点站预算） |

## 命令与结果

- `flutter analyze`：No issues found
- `flutter test`：**218 全部通过**（含新增 9 条时间线用例）
- `flutter build web --release`：构建成功，`main.dart.js` 2,958,279 字节

## 部署

- 构建参数使用 `https://{{DEMO_HOST}}:8443/{facts,gw,privacy,voice,companion,director,tts}` 与 `wss://.../realtime`。
- 已替换国内 VM `/opt/fc/web`，旧版本备份 `/opt/fc/web.bak-20261203`。
- 公网校验：`index=200`、`main.dart.js=200`，编译产物中 `/v1/matches/` 出现 3 次（列表、快照、时间线）。

## 已知限制

- **不显示卡牌、换人、裁判判罚、球场争议**：后端事实槽位仍是 `match_stage / goal_event / match_end`，没有这些事件。UI 遇到新 `kind` 只会显示中性「事件」。要呈现这些颗粒度，需另立后端合同（新槽位、可累加冲突规则、companion 事件列表）。
- 「争议」不应建成事件类型，而应体现为事件的待确认/冲突/已更正状态。
- 共享显示模式暂不提供入口（保守）。
- 事件线不做实时推送，重新打开需重新展开。

## 回退

1. 前端回退：恢复 `/opt/fc/web.bak-20261203` 到 `/opt/fc/web`。
2. 代码回退：删除三个新文件与 `main.dart` 插入点、恢复 `keyboard_test.dart` 的遍历次数。
3. 无后端、契约、数据变更。
