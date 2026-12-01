# CP6a 交接卡：呈现模式与房间骨架

> 阶段：CP6a（53 号施工设计「Flutter 观赛端与多端降级」CP6a）
> 变更：`openspec/changes/add-presentation-mode-and-room-shell/`
> 日期：2026-11-28

## 1. 用户结果

- 房间页只剩**一个模式词**「呈现方式」：文字优先 / 安静陪看 / 紧凑陪看 / 舞台陪看，默认安静陪看。旧的三档可见性与「安静看球」「低动态」开关从界面移除，不再出现两套互相矛盾的状态。
- 选中模式后角色画面**立刻**收缩或出现（舞台本地先生效），随后才同步到服务端；任一写入失败就回到原模式并给一句中性说明。
- **防剧透档位第一次有界面入口**：严格保护 / 平衡陪看 / 快速资讯，进房即可看到当前档位并切换，冲突时重读而不是本地覆盖。
- 房间顶部是事实头：双方、比分或「暂不可确认」、事实状态与更新时间；比分未知时不出现 `0 : 0`。
- 本场控制面常驻：防剧透、静音、结束（页面底部的结束按钮仍是同一个入口）；共享显示或会话结束后整体禁用但仍可见。
- 选「舞台陪看」时界面明确写「完整舞台尚未开放，本版与紧凑陪看相同」，避免名不副实。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 用户端 | `apps/companion_client/lib/presentation/presentation_mode.dart`（新增） | 四模式枚举、默认 `quiet`、`derivePresentation()` 派生表、`fromWire()` 回落、起始模式推断 |
| 用户端 | `apps/companion_client/lib/presentation/mode_switch.dart`（新增） | 两次写入编排：舞台先生效、控制随后；失败按切换前**实际值**回滚；只有控制与舞台两个出口 |
| 用户端 | `apps/companion_client/lib/match_room/room_shell.dart`（新增） | 房间壳：只负责滚动与页边距 |
| 用户端 | `apps/companion_client/lib/match_room/fact_header.dart`（新增） | 事实头；双方名字分开渲染，不与页面标题拼出第二个「A vs B」 |
| 用户端 | `apps/companion_client/lib/match_room/control_surface.dart`（新增） | 防剧透三档、静音、结束；禁用但可见 |
| 用户端 | `apps/companion_client/lib/match_room/presentation_picker.dart`（新增） | 四模式选择与 `stage` 等价说明 |
| 用户端 | `apps/companion_client/lib/main.dart` | `SessionInfo.spoilerMode`；房间页改用上述组件；移除旧三档与三个开关；`_patchControls` 返回是否成功；`_setMode` / `_setSpoilerMode` |
| 用户端 | `apps/companion_client/test/presentation_mode_test.dart`（新增） | 表驱动派生（含 `lowMotion == null`）、非法值回落、起始推断 |
| 用户端 | `apps/companion_client/test/mode_switch_test.dart`（新增） | 成功顺序、控制失败回滚舞台、舞台失败回滚控制、409 不强行覆盖、仅两个出口 |
| 用户端 | `apps/companion_client/test/match_room_test.dart`（新增） | 比分未知不给 0:0、200% 字号窄屏下控制可见、picker 不并列三档 |
| 用户端 | `apps/companion_client/test/widget_test.dart` | 改写三处与新规格冲突的旧用例（模式入口、旧开关、静音）；新增共享显示下控制面禁用 |
| 服务 | `services/gateway/cmd/gateway/main.go` | 共享显示白名单投影补 `spoiler_mode`（只加字段，无新端点）；共享设备看不到错档位 |
| 服务 | `services/gateway/cmd/gateway/main_test.go` | 新增 `TestSharedSessionViewCarriesSpoilerMode` |
| 门禁 | `scripts/web-scenario.ps1`（新增） | CP6a w1–w5，15 条检查 |
| 门禁 | `scripts/acceptance.ps1` | `ValidateSet` 增加 `CP6a` 并接上 `web-scenario.ps1` |
| 文档 | `docs/handover/CP6a.md`（本文件） | 交接卡 |

服务端其余接口、迁移与 `packages/contracts` 无改动：`PATCH /controls` 早已支持 `quiet`、`text_only`、`low_motion`、`spoiler_mode` 与 `expected_version`；舞台 `PATCH` 也已带版本。唯一的服务端改动是共享投影补一个既有字段（见 §4.1）。

## 3. 命令与结果

```powershell
cd apps/companion_client; flutter analyze
# No issues found

cd apps/companion_client; flutter test
# All tests passed（100 个）

go build ./services/gateway/... && go vet ./services/gateway/... && go test ./services/gateway/...
# ok

pwsh scripts/web-scenario.ps1 -Case all
# 结果：通过 15 / 失败 0（w1–w5）

pwsh scripts/scenario-shared-display.ps1
# 结果：通过 18 / 失败 0（共享投影加字段后仍不含私人文本）

pwsh scripts/acceptance.ps1 -Stage CP6a -ProductDocsRoot product/docs
# 结果：通过 4 / 失败 0 / 未实现 0 / 未配置 0 → 通过
# 报告：docs/acceptance/CP6a-20261128.md

# 回归（任务 4.4）
pwsh scripts/acceptance.ps1 -Stage CP5a -ProductDocsRoot product/docs   # 通过 4 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP5d -ProductDocsRoot product/docs   # 通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4a -ProductDocsRoot product/docs   # 通过 5 / 失败 0
```

w1–w5 覆盖：进房 3 秒内可读且控制可见（接口时延 + widget 断言）；四模式派生字段与事实快照不变；切模式只有控制与舞台两个出口；旧版本写入 409 且字段不变、失败回滚由确定性单测证明；防剧透 `strict` 后舞台状态为 `quiet`；360×640、200% 字号下四模式与三件控制仍可见。

## 4.1 复查修正（`/code-review` 后）

初版有三处与任务 2.1/2.2 不符，已修并补测：

1. **比分未确认仍显示 `0 : 0`。** facts 的投影在任何状态下都给非空比分（`ledger.go` 的 `Project`），页面又直接透传，导致 `waiting` 时也显示数字。`FactHeader` 现在接收 `completeness`，只在 confirmed / corrected / retracted 时给数字（与 `SnapshotInfo.display` 同一规则）。
2. **已更正 / 已撤回被标成「已确认」。** facts 在 corrected/retracted 时 `state` 仍是 `confirmed`，语义在 `completeness`；事实头改为完整性优先。
3. **共享显示下控制面仍可点，且档位会显示错。** `disabled` 现在包含 `displayMode != 'personal'`；`sharedSessionView` 补 `spoiler_mode`，投屏时看得到真实档位但改不了。
4. **重进房间时模式与舞台不一致。** 用户选过「文字优先」后舞台持久化为 `hidden`，但 `quiet` 仍是 true，只按会话推断会显示「安静陪看」。舞台配置读完后现在按可见性校准一次；用户手动选过后不再覆盖。

新增测试：确认中同传 0/0 不显示比分、已撤回显示「此前事件已撤回」、共享显示下三档禁用但仍可见、共享投影带 `spoiler_mode`。

## 4. 未解决风险

1. **`quiet` 的"保持低动态"只保证不写，不保证可恢复。** 切到 `text_first` 会写 `low_motion=true`，切到 `compact` 会写 `false`；此后回到 `quiet`（派生值为 `null`）不会把用户的原始值写回去。要真正"记住用户设置"，需要客户端单独保存偏好或把派生表改成总函数——见 design D2 的代价说明，归档前值得定一下。
2. **失败回滚与主规格「保持更保守的本地状态」存在张力。** design D4 要求回滚到原模式，回滚会把已收缩的角色重新显示出来；本次按 D4 实现。若以后认为"失败必须留在更保守状态"，需要同时改 design 与 `mode_switch.dart`。
3. **「非法模式值」没有外部来源。** design D1 定死模式不进合同，`fromWire()` 目前只被测试与防御性调用触达；场景靠单测证明，没有真实入口。
4. **`stage` 模式名不副实。** 本版等同 `compact`，界面已注明；真正开放要等 52 号附录 A 的门。
5. **模式不跨设备、不跨场。** 换设备或重开页面按会话 `quiet` 回落到安静陪看；"记住本场偏好"需要许可卡，属于后续变更。
6. **`low_motion` 派生与许可卡的 `low_motion_default` 没有联动。** 许可卡里的低动态默认值目前不进入会话控制；切模式会写会话级 `low_motion`，两者谁是用户本意需要在后续变更里定清。
7. **结束入口的归属。** `ControlSurface` 组件支持「结束」三件齐全（组件测试覆盖），但房间页把它设为 `showEnd: false`，由底部常驻的结束按钮承担同一动作，避免两个入口。页面层面的"三件"因此是"控制面两件 + 底部常驻结束"。
8. **共享显示下 `PATCH /controls` 与 `PATCH /environment` 仍返回完整会话对象**（既有问题，本次未修）。共享设备绕过界面直接调用会看到 `subject_kind`、`started_at`、`last_seen_at`。建议另开修复，让这两个响应也走 `sharedSessionView`。

顺带修复：`_RoomPageState.dispose` 原先先 `disposeSession()`（触发通知）再摘监听，已结束房间在拆卸时会命中 defunct 断言。本次先摘监听再置关闭，`widget_test.dart` 中 4 个历史失败的「已结束」用例随之转绿。这项不属于 CP6a 规格，但在同一页面且是门禁变绿的前提，记录在此。

## 5. 迁移与回退

- 无数据库迁移，无合同变更；模式是纯客户端派生，不写入偏好或用户资料。
- **回退方法**：删除 `lib/presentation/` 与 `lib/match_room/`，把 `main.dart` 的房间页改回旧的可见性三档与三个开关，删除 `scripts/web-scenario.ps1` 与 `acceptance.ps1` 的 `CP6a` 分支即可；服务端无需回退。

## 6. 下一阶段阻塞项

- CP6b（快照与版本收敛）依赖本变更放行后开始。
- 风险 1、2 若要改语义，应在归档前更新 `specs/presentation-mode/spec.md` 与 `design.md`，否则下一个变更会按现在的字面继续实现。
