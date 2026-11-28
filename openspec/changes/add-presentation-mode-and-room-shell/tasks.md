# Tasks

## 1. 呈现模式与派生

- [x] 1.1 新建 `lib/presentation/presentation_mode.dart`：四模式枚举、默认 `quiet`、`derive()` 返回 `(stageVisibility, quiet, lowMotion?)`；验证：表驱动单测覆盖四行派生，含 `lowMotion == null` 的"保持原值"分支
- [x] 1.2 单测断言：`text_first` 强制 `low_motion=true`；`quiet` 不改 `low_motion`；`compact`/`stage` 均为 `compact` 可见性
- [x] 1.3 非法模式值回落 `text_first` 并在界面说明；验证：单测

## 2. 房间壳拆分

- [x] 2.1 新建 `lib/match_room/fact_header.dart`：双方、比分或"暂不可确认"、更新时间、事实状态；验证：`flutter analyze` 通过，比分未知时不显示 0:0
- [x] 2.2 新建 `lib/match_room/control_surface.dart`：防剧透档位、静音、结束三件常驻控制；验证：三件在 360×640 下可见（widget 测试）
- [x] 2.3 新建 `lib/match_room/presentation_picker.dart`：四模式选择，含"舞台模式当前等同紧凑"的说明；验证：analyze + widget 测试
- [x] 2.4 `lib/main.dart` 的 `RoomPage` 改用上述组件，**移除**旧的安静/低动态/仅文字/舞台三档开关；验证：界面上不再出现单独的低动态或可见性三档；`flutter analyze` 通过
- [x] 2.5 防剧透档位接入 `PATCH /controls`（带 `expected_version`）；冲突时重读并提示已更新；验证：w4/w5

## 3. 切换行为

- [x] 3.1 切模式时同时写控制与舞台可见性，任一失败回滚到原模式；验证：单测（失败分支）+ w3
- [x] 3.2 切模式不触发权限弹窗、不产生音频请求；验证：w2 断言无权限与音频调用
- [x] 3.3 切模式不改事实、控制版本语义与语音许可；验证：w2

## 4. 门禁与证据

- [x] 4.1 新建 `scripts/web-scenario.ps1`，实现 `-Case w1..w5`；验证：逐个返回 0
- [x] 4.2 覆盖 w1（进房三秒内控制可见，widget 断言）、w2（四模式派生正确且不改事实）、w3（切模式失败回滚）、w4（防剧透切 strict → 舞台安静）、w5（200% 字号下四控制仍可见）；验证：w1–w5 全绿
- [x] 4.3 `acceptance.ps1` 的 `ValidateSet` 增加 `CP6a` 并接上脚本；验证：`acceptance.ps1 -Stage CP6a` 返回 0
- [x] 4.4 回归：`-Stage CP5a`、`-Stage CP5d`、`-Stage CP4a` 仍全绿；验证：三份报告通过
- [x] 4.5 写 `docs/handover/CP6a.md`：用户结果、改动文件、命令与结果、未解决风险（含两套开关过渡、两次写失败）、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-presentation-mode-and-room-shell`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/presentation-mode|stage-visibility/spec.md`。
- 归档提交命名示例：「界面上只留一个模式词，防剧透终于能改」。
- CP6b（快照与版本收敛）依赖本变更放行后开始。
