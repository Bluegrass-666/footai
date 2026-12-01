# CP3a 人工验收清单

> 用途：脚本判得了状态码，判不了"用户是否真没被声音打扰"。本清单只覆盖 CP3a 可达的三项；
> 听感与播放中打断属 CP3b（打开真实声音之后）。
>
> 变更：`add-tts-contract-and-stub` ｜ 契约 1.8.0 ｜ 前置：`text_only` 仍为 `true`。

## 执行前提

1. `docker compose --env-file .env.local -f infrastructure/compose/compose.yaml up -d`
2. 迁移已跑；gateway / facts / companion / tts 按 `scripts/companion-tts-scenario.ps1` 的方式启动（端口 1808x）
3. 前端按既有方式起在 5173，flt 语义树开启后按 ref 操作

## 三项

### 1. 仅文字会话不发起任何音频

- 在房间页问一句，等正文出现。
- **通过**：正文出现后没有任何声音，页面里不存在 `audio` 元素，状态行不出现"正在说话"。
- 观察：`document.querySelectorAll('audio').length = 0`；截图 `shots/CP3-text-persist.png`。

### 2. 共享显示下不出声

- 打开「共享显示」开关，再问一句。
- **通过**：界面出现"已切换到共享显示：私人资料不会在这台设备显示。"，仍然没有声音、没有音频元素。
- 观察：同上，截图 `shots/CP3-shared-display.png`。

### 3. 声音能力仍关闭，无法被用户打开

- 尝试把会话改成允许声音（`PATCH /v1/watch-sessions/{id}/controls`，`text_only=false`，带当前 `control_version`）。
- **通过**：返回 `409 capability_unavailable`，会话仍为仅文字；房间页没有"声音"开关可点。
- 观察：`{"code":"capability_unavailable","message":"本版本没有声音输出，现在只能保持仅文字"}`。

## 记录

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 1 仅文字不出声 | 通过 | `docs/acceptance/shots/CP3-text-persist.png`，音频元素 0 个 |
| 2 共享显示不出声 | 通过 | `docs/acceptance/shots/CP3-shared-display.png` |
| 3 声音无法打开 | 通过 | 控制接口返回 409 `capability_unavailable` |

执行时间：2026-11-28 05:32（本机，Flutter web 构建 03:18，前端音频改动为休眠路径，三项行为不受构建时间影响）。

## 不属于本清单

- 听感与音色：CP3b 打开真实声音后单独验。
- 播放中打断（V3）：需要真实播放，属 CP3b。
- 结束后迟到音频（V4）：需要真实播放，属 CP3b；CP3a 用 ct1/ct3 覆盖服务端一侧。
