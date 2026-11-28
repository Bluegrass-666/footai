# Tasks

## 1. 能力探测

- [x] 1.1 新建 `lib/capabilities/capability_probe.dart`：四态枚举 `CapabilityState { available, needs_user_action, temporarily_unavailable, not_supported }`、三类能力键与每态一句文案；探测 MUST 是只读（不请求权限、不打开麦克风）；验证：单测覆盖 4×3 文案表，断言探测期间零权限请求
- [x] 1.2 麦克风探测：优先读 `navigator.permissions.query({name:'microphone'})`，不可用时回落到"未知 → needs_user_action"；把既有三个失败码映射到四态（`permission_denied`→`needs_user_action`、`device_unavailable`→`temporarily_unavailable`、`unsupported`→`not_supported`）；验证：单测映射表 + 面板接入后失败文案不变
- [x] 1.3 音频播放探测：用一次静音 `AudioContext` 读取状态（`suspended`→`needs_user_action`、创建失败→`not_supported`、被策略阻止→`temporarily_unavailable`），读完立即 `close()`；验证：单测（注入假上下文）
- [x] 1.4 舞台资源探测：静态资源与渲染支持可用性，返回四态之一；失败不抛异常；验证：单测

## 2. 分步入口

- [x] 2.1 声音默认关闭：房间页新增"开启声音"入口，点击后带 `expected_version` 写 `text_only=false`，失败（409/网络）回滚并说明；验证：widget 测试（默认不出声、写入成功后可播放、失败回滚）
- [x] 2.2 声音状态 MUST 有文字：面板常驻"本场声音已关闭 / 正在播放 / 声音暂时不可用"三类文案之一；验证：widget 测试
- [x] 2.3 麦克风入口接入探测结果：`needs_user_action` 时按钮可点并说明"点了才请求"；`not_supported` 时禁用并说明不支持；验证：widget 测试三态
- [x] 2.4 拒绝麦克风后不再自动请求；本场结束或 D2 时入口禁用；验证：单测 + widget 测试
- [x] 2.5 禁用项不以动画、波形、嘴型作为唯一状态；控制面保持可读；验证：widget 测试断言存在文字说明

## 3. 客户端降级

- [x] 3.1 新建 `lib/match_room/client_degradation.dart`：纯函数 `deriveClientLevel({mode, syncState, consecutiveFailures, capabilities})` → `D0–D3`；验证：表驱动单测（含模式、连接、资源三类输入）
- [x] 3.2 连续三次失败进 D2：由 `SnapshotStore.consecutiveFailures >= 3` 触发；验证：单测 + widget 测试（w14 的断网部分）
- [x] 3.3 自动降级只停能力：D2 以下停舞台呈现、停自动声音、禁语音入口，保留快照、文字、控制与结束；验证：widget 测试（六项核心任务可用）
- [x] 3.4 不覆盖用户选过的模式：`_modeChosen` 为真时只停能力；未选过时才收敛到 `text_first`；验证：两条单测（选过 / 未选过）
- [x] 3.5 自动变化有可见说明与用户主动恢复：状态行说明"网络不稳，已收起角色画面"，恢复按钮走一次能力探测；恢复不补播；验证：widget 测试（说明文案 + 恢复路径）
- [x] 3.6 舞台级别取客户端级别的子集，不另立判定；验证：单测（同一输入下舞台可见性与级别一致）

## 4. 门禁与证据

- [x] 4.1 `scripts/web-scenario.ps1` 增 `w11–w15`：w11 关闭舞台后六项核心任务可用；w12 未点"开启声音"时无音频请求、点了才播放；w13 拒绝麦克风回文字且不重复请求；w14 连续失败三次进 D2 且音频中断不续播；w15 四态各有可行动文案；验证：`-Case all`（w1–w15）返回 0
- [x] 4.2 `acceptance.ps1` 的 `ValidateSet` 增 `CP6c`，接上 `web-scenario.ps1 -Case all` 与客户端测试；CP6c 段 MUST 同时跑 w1–w10（回归）；验证：`acceptance.ps1 -Stage CP6c` 返回 0
- [x] 4.3 回归：`-Stage CP6a`、`-Stage CP6b`、`-Stage CP5a`、`-Stage F5` 仍全绿；验证：报告通过
- [x] 4.4 写 `docs/handover/CP6c.md`：用户结果、改动文件、命令与结果、未解决风险（含 D5 与任务卡字面差异、真实授权的未验证项）、回退方法

## Workflow follow-up

- 归档前跑 `openspec validate add-staged-capability-entries`，再用 `/opsx:archive` 并入 `openspec/specs/capability-entry` 与 `openspec/specs/client-degradation`。
- 归档提交命名示例：「关掉角色和声音，核心任务一样不少」。
- CP6d（多端矩阵与无障碍）依赖本变更放行后开始；w16–w20 的语义顺序要把本轮新增的状态行与能力说明一并纳入阅读顺序。
