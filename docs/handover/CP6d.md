# CP6d 交接卡：多端矩阵与无障碍

> 阶段：CP6d（53 号施工设计「Flutter 观赛端与多端降级」CP6d，四轮最后一轮）
> 变更：`openspec/changes/add-web-matrix-and-accessibility/`
> 日期：2026-11-29

## 1. 用户结果

- **读屏能按顺序读完一页**：比赛与事实 → 本场控制 → 当前状态 → 对话 → 舞台 → 操作。顺序用语义 sortKey 与焦点遍历序同时表达，读到的顺序和 Tab 的顺序是同一个顺序。
- **控件会说自己是谁**：防剧透档位读出"防剧透档位 严格保护，已选中"，呈现方式读出"呈现方式 安静陪看"，声音入口读出"开启声音 · 本场声音已关闭"。纯装饰（角色圆形图标）不进语义树。
- **播报不吵**：只有五类变化会主动念（更正、控制生效、语音开始/停止、本场结束、严重降级）；同类消息 3 秒内只念一次，3 秒内最多 2 条；轮询刷新完全不播报。
- **键盘能走完**：Tab 依次到档位 → 呈现方式 → 声音 → 结束，焦点环在键盘模式下可见，Enter 生效；舞台出现或更新不抢焦点。
- **字号放大不丢控制**：360×640、200% 字号下结束按钮仍在视口内（按钮改为最小高度而非写死 48，文字放大后按钮跟着长高），其余关键控制可滚到。
- **四格矩阵有据可查**：`scripts/web-matrix.ps1` 产出四份格报告与一份汇总，每格结论只能是"通过/未验证"；V1–V15 每条有归属。**Windows 两格已由负责人人工执行并通过**（Chrome 158.0.8127.37、Edge 158.0.4370.45，2026-11-29，八步全通过）；macOS 两格仍为"未验证"。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 用户端 | `lib/accessibility/semantic_order.dart`（新增） | 六段分区枚举、`SemanticSection`（sortKey + FocusTraversalOrder 同序）、`Decorative` |
| 用户端 | `lib/accessibility/announcer.dart`（新增） | 五类白名单、3 秒去重、窗口上限 2、丢弃留痕、`reset()` |
| 用户端 | `lib/main.dart` | 六个分区接线；`FocusTraversalGroup(OrderedTraversalPolicy)`；播报器注入与五个发射点；底部按钮改最小高度 |
| 用户端 | `lib/match_room/control_surface.dart` | 档位 chips 与声音入口的语义标签/状态 |
| 用户端 | `lib/match_room/presentation_picker.dart` | 四种模式的语义标签与选中态 |
| 用户端 | `lib/voice/voice_panel.dart` | 开始说话按钮的语义值、语音开始/停止的播报回调 |
| 用户端 | `lib/stage/stage_placeholder.dart` | 装饰圆形图标 `ExcludeSemantics` |
| 用户端 | `test/accessibility_test.dart`（新增） | 分区顺序表、六分区接线、标签与选中态、装饰排除 |
| 用户端 | `test/announcement_test.dart`（新增） | 去重、限流、空消息、reset；房间页只在五类上播报 |
| 用户端 | `test/keyboard_test.dart`（新增） | Tab 顺序、焦点环模式、舞台不抢焦点、Enter 生效、200% 字号、无持续动画、降级有文字 |
| 门禁 | `scripts/web-matrix.ps1`（新增） | 构建 + 起静态服务 + 确定性无障碍测试 + 四格清单与汇总（**不宣称任何格通过**） |
| 门禁 | `scripts/acceptance.ps1` | `ValidateSet` 增 `CP6d`；CP6d 段连 w1–w15 回归并跑矩阵脚本（`-NoServe`） |
| 文档 | `docs/acceptance/CP6-web-manual-check.md`（新增） | 8 步人工清单 + 读屏 4 步 + 回填规则 |
| 文档 | `docs/acceptance/CP6-web-{windows-chrome,windows-edge,macos-chrome,macos-safari}-20261129.md`（新增） | 四格报告，结论均为未验证 |
| 文档 | `docs/acceptance/CP6-web-matrix-20261129.md`（新增） | 汇总 + V1–V15 归属 |
| 文档 | `docs/handover/CP6d.md`（本文件） | 交接卡 |

服务、迁移与 `packages/contracts` 均无改动。

## 3. 命令与结果

```powershell
cd apps/companion_client; flutter analyze
# No issues found

cd apps/companion_client; flutter test
# All tests passed（171 个，新增 18 个）

cd apps/companion_client; flutter build web
# ✓ Built build\web

pwsh scripts/web-scenario.ps1 -Case all
# 通过 37 / 失败 0（w1–w15）

pwsh scripts/web-matrix.ps1 -Platform all
# 脚本检查：通过 5 / 失败 0；四格结论：未验证（需人工执行）
# 产出：CP6-web-windows-chrome/edge、macos-chrome/safari、CP6-web-matrix-20261129.md

FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6d
# 通过 5 / 失败 0 / 未实现 0 / 未配置 0 → 通过
# 报告：docs/acceptance/CP6d-20261129.md

# 回归（任务 5.6）
CP6a 4/0 · CP6b 5/0 · CP6c 5/0 · CP5a 4/0 · F5 13/0 —— 全部通过
```

w16–w20 对应的确定性证据：w16 语义顺序（`accessibility_test.dart` 六分区 + 舞台在对话后）、w17 Tab 可达与焦点环（`keyboard_test.dart`）、w18 200% 字号（`keyboard_test.dart`）、w19 播报（`announcement_test.dart` 五类 + 不打断）、w20 四格矩阵（`web-matrix.ps1` + 四份格报告，结论未验证）。

## 4. 未解决风险

1. **四格里有两格有人的结论。** Windows Chrome 与 Windows Edge 均已人工执行并八步通过（报告：`docs/acceptance/CP6-web-windows-chrome-20261129.md`、`CP6-web-windows-edge-20261129.md`，含浏览器版本与逐项结果，但**两格都没有留存截图**）。macOS Chrome、macOS Safari 两格仍为"未验证"；屏幕阅读器与音频中断（V9/V11）也未执行。任何一格要变成"通过"，必须同样带浏览器版本、时间与逐项结果。
1b. **矩阵脚本曾有两个会让这一格白做的缺陷，已修：** 默认端口 18300 不在 `CORS_ALLOWED_ORIGINS` 里（浏览器拦掉全部接口请求，页面能开但数据为空）；以及每次运行都会重写四格报告，会抹掉人工回填的结论。现在默认端口改为 5173，且已存在的格报告一律保留不覆盖。
2. **语义顺序只对当前结构成立。** 顺序靠 `SemanticSection.order` 常量维持；以后在页面上插块时若忘记套 `SemanticSection`，读屏顺序会退回 widget 树顺序。`accessibility_test.dart` 的"六分区都在页面上"是防漂移的硬门。
3. **`OrdinalSortKey` 与 `OrderedTraversalPolicy` 的行为差异未被真实读屏验证。** widget 测试能证明遍历序与 sortKey 存在，证明不了 NVDA/VoiceOver 的实际朗读顺序——这条要等矩阵执行。
4. **播报走 `SemanticsService.sendAnnouncement(View.of(context), …)`。** 已做帧后延迟，避免 initState 期间取 View 的断言；但 Web 上不同读屏对 `Assertiveness` 的处理不同，未实测。
5. **限流窗口 3 秒 / 上限 2 条是估算值。** 真实使用中如果仍嫌吵，调 `Announcer` 的构造参数即可，不需要改业务。
6. **`Decorative` 只包了舞台的圆形图标。** 若后续加入背景图、渐变、图标装饰，需要逐个套 `ExcludeSemantics`；没有自动化检查能发现漏套（只能靠人工读屏或矩阵第 9–12 步）。
7. **矩阵脚本的静态服务是线程作业。** 用 `-NoServe` 时只做构建与测试；起服务模式下脚本常驻，按 Ctrl+C 结束。CI 里用 `-NoServe`。
8. **53 号阶段结论不变**：四轮放行后只证明"任何端上都能不看角色、不听声音、不给麦克风把事实、保护、静音与结束做完"；用户价值、生产可靠性与合规不在其中。

## 5. 迁移与回退

- 无数据库迁移、无合同变更、无新增依赖（明确不引 Playwright / package.json）。
- **回退方法**：删除 `lib/accessibility/`；`main.dart` 去掉六个 `SemanticSection` 包裹、`FocusTraversalGroup` 与播报器（恢复一次性 `_loadSnapshot` 无关，CP6b 已处理）；三个组件去掉 `Semantics` 包装；删除 `scripts/web-matrix.ps1`、`docs/acceptance/CP6-web-*`，`acceptance.ps1` 去掉 `CP6d` 分支。

## 6. 53 号阶段收尾

四轮（CP6a–CP6d）已全部放行。按 53 施工设计 §11，接下来按顺序：时间线（需事实侧端点）→ 55 号实时通道 → 原生壳（需真机）→ 52 号三道门。

四格矩阵是唯一未消的证据缺口，建议在进入下一阶段前先做一次 Windows 两格的人工回填——它能最快暴露"我们以为通过、其实别人机器上不行"的问题。
