# CP6c 交接卡：舞台与音频分步入口

> 阶段：CP6c（53 号施工设计「Flutter 观赛端与多端降级」CP6c）
> 变更：`openspec/changes/add-staged-capability-entries/`
> 日期：2026-11-29

## 1. 用户结果

- **能力探测四态**：麦克风、声音播放、角色画面各给出"可用 / 需用户动作 / 暂时不可用 / 不支持"，每态一句能指导下一步的话。进房**不探测、不申请权限**：只有点了"开始说话"或"开启声音"才探测。
- **声音从开关变成入口**：控制面常驻"声音"，下面一句状态（本场声音已关闭 / 已开启；回复到达时会播放 / 暂时无法播放），一个按钮在"开启声音 / 关闭声音"之间切换。默认关闭，点了才写 `text_only=false`。
- **麦克风**：进房不探测；点"开始说话"时先做只读探测；明确不支持就置灰并说明，不再反复请求；拒绝许可映射成"需用户动作"（可改主意），不是永久不支持。
- **客户端降级**：连续三次快照失败自动进 D2——收起角色画面、停自动声音、关语音入口，保留事实、文字、全部控制与结束，并在状态行留下一句"网络不稳，已收起角色画面…"。
- **不覆盖用户选择**：用户手动选过呈现模式时，自动降级只停能力；从没选过的人才收敛到文字优先。恢复由用户主动触发（"重新获取"或重新开声音），不补播。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 用户端 | `lib/capabilities/capability_probe.dart`（新增） | 四态枚举、三类能力、`capabilityCopy()` 文案表、失败码映射、`CapabilityProbe`（只读、只探测被问到的那类） |
| 用户端 | `lib/capabilities/capability_platform.dart`（新增） | 平台端口抽象 + 条件导入工厂 |
| 用户端 | `lib/capabilities/capability_platform_web.dart`（新增） | 只读探测：`navigator.permissions.query`、试建并立即关闭 `AudioContext`、2D 画布探测 |
| 用户端 | `lib/capabilities/capability_platform_stub.dart`（新增） | 非 web 桩：返回"需用户动作"，界面走正常路径 |
| 用户端 | `lib/match_room/client_degradation.dart`（新增） | `ClientLevel` D0–D3、`deriveClientLevel()`、`moreConservative()`、`modeAfterDegradation()`、各级允许项与说明 |
| 用户端 | `lib/match_room/control_surface.dart` | 静音开关改为"声音"入口 + 状态行 + 单按钮；能力不可用时置灰 |
| 用户端 | `lib/voice/voice_panel.dart` | 能力行、探测前置（点了才探测）、失败码回传、禁用原因 |
| 用户端 | `lib/match_room/snapshot_store.dart` | 失败次数变化即使状态不变也通知（降级判定需要这个输入） |
| 用户端 | `lib/main.dart` | 探测、级别派生与合并、舞台按级别收敛、`voiceAllowed` 随级别、`_setSound()`、状态行并入级别说明 |
| 用户端 | `test/capability_probe_test.dart`（新增） | 探测时机、四态文案、失败码映射 |
| 用户端 | `test/client_degradation_test.dart`（新增） | 派生规则、只向保守、允许项、模式不被覆盖、舞台子集 |
| 用户端 | `test/room_capability_test.dart`（新增） | w11–w15 的界面断言（注入假平台与假同步器） |
| 用户端 | `test/match_room_test.dart`、`test/widget_test.dart` | 随"声音入口"改写三处旧断言 |
| 门禁 | `scripts/web-scenario.ps1` | 新增 `w11`–`w15`（共 10 条）；报告 `stage` 按用例推导 |
| 门禁 | `scripts/acceptance.ps1` | `ValidateSet` 增加 `CP6c`；CP6c 段连 w1–w15 一起跑并跑客户端全量测试 |
| 文档 | `docs/handover/CP6c.md`（本文件） | 交接卡 |

服务、迁移与 `packages/contracts` 均无改动：能力探测全在客户端，不新增端点。

## 3. 命令与结果

```powershell
cd apps/companion_client; flutter analyze
# No issues found

cd apps/companion_client; flutter test
# All tests passed（153 个，新增 22 个）

cd apps/companion_client; flutter build web
# ✓ Built build\web（38.6s）——顺带证明 web-only 的探测实现能编译

pwsh scripts/web-scenario.ps1 -Case all
# 结果：通过 37 / 失败 0（w1–w15）

FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6c
# 结果：通过 5 / 失败 0 / 未实现 0 / 未配置 0 → 通过
# 报告：docs/acceptance/CP6c-20261129.md

# 回归（任务 4.3）
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6a   # 通过 4 / 失败 0
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6b   # 通过 5 / 失败 0
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP5a   # 通过 4 / 失败 0
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage F5     # 通过 13 / 失败 0
```

w11–w15 覆盖：关掉舞台/舞台资源不可用时六项核心任务仍在；未点"开启声音"时既不出声也不探测；麦克风不支持点一次就说明、拒绝许可算"需用户动作"；连续失败三次进 D2 且模式收敛、D2 及以下不允许自动声音；四态各有可行动文案。

## 4. 未解决风险

1. **真实浏览器授权未验证。** w11–w15 全部是确定性断言（注入假平台）。真实 `getUserMedia` 授权流程、Safari 的 `AudioContext` 手势限制、`navigator.permissions` 的浏览器差异，只能在 CP6d 的四格矩阵里人工确认；本轮报告里这几格必须写"未验证"。
2. **与 53 任务卡字面的差异（design D5）。** 任务卡写"连续失败三次 → 进 D2 文字优先"；本轮落成"D2 停能力，只有用户没选过模式时才收敛到文字优先"。用户选过的模式不会被网络改掉。若产品要的是无条件切文字优先，改 `modeAfterDegradation()` 一处即可，但需要同时改 spec。
3. **任务 2.2 的"正在播放"文案仍由 `AskPanel` 自己给。** 控制面给的是关闭 / 已开启 / 不可用三类；播放中的状态在上方回话面板里（既有实现）。两处不重复，但也意味着声音状态不是单一出口。
4. **自动降级不写服务端。** 模式收敛只发生在本地呈现层（模式不进合同），重进房间会回到会话里的 `quiet`。这是有意的：不在用户没操作时改其偏好。
5. **舞台资源探测只看 2D 画布。** 真正的资产可用性由台账与 `check-assets.ps1` 管，客户端不预载；若将来接渲染 SDK，探测要跟着加"能否拿到 WebGL 上下文"。
6. **`_level` 单调但不持久。** 页面重建（`setState`）不重置，但换页重进会从 D0 重新派生；这是期望行为，记录在此以免被当成 bug。
7. **探测的 `needsUserAction` 在多浏览器下语义略宽。** `permissions.query` 在部分浏览器对 `microphone` 返回 `prompt` 或不支持该 descriptor，都归到"需用户动作"——宁可让用户点一次，也不谎称可用。

## 5. 迁移与回退

- 无数据库迁移、无合同变更、无新增端点。
- **回退方法**：删除 `lib/capabilities/` 与 `lib/match_room/client_degradation.dart`；`control_surface.dart` 恢复 `静音` 开关；`voice_panel.dart` 去掉能力行与探测前置；`main.dart` 去掉级别派生与舞台收敛；`scripts/web-scenario.ps1` 去掉 w11–w15，`acceptance.ps1` 去掉 `CP6c` 分支。服务端无需回退。

## 6. 下一阶段阻塞项

- CP6d（多端矩阵与无障碍）依赖本变更放行后开始。
- CP6d 的语义阅读顺序要把本轮新增的三类文本纳进去：同步状态行、级别说明、能力说明行；w16 的"事实 → 控制 → 状态 → 对话 → 舞台 → 输入"需要明确这三行各归哪一段。
