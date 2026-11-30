# Proposal

## Why

CP6d 四格浏览器矩阵的 macOS 两格在 2026-11-29 人工执行后判为未通过（`docs/acceptance/CP6-web-macos-chrome-20261129.md`、`-safari-20261129.md`）。失败项里有一部分是环境配置：gateway 未设 `VOICE_CAPABILITY`，按 `voice-capability` 规格默认关闭时房间里本就不出现声音入口，这一项不该被当成缺陷。

但另外几条与声音配置无关，是 `accessible-room` 已经写进主规格的承诺，两个浏览器、两个不同视口高度都能复现：

1. 进入本场后首屏看不到「本场控制」（防剧透三档），要滚动才出现，与「三秒内看到档位」的验收条件冲突。
2. Tab 顺序是 呈现方式 → 本场控制，而规格要求 Tab 顺序与语义阅读顺序一致（`openspec/specs/accessible-room/spec.md:53`），矩阵清单写的是 档位 → 呈现方式 → 声音 → 结束。
3. Enter 生效后再按 Tab 不前进到相邻控件，会跳回本组之前；第 12 次 Tab 落到「发送」而非「结束本场」。
4. 焦点只有灰色底高亮，Safari 报告明确写「不是独立描边焦点环」，规格要求可见焦点环。

现有 `keyboard_test.dart` 只断言 Tab 顺序非递减、并检查几个标签能 Tab 到（`apps/companion_client/test/keyboard_test.dart:90-111`、`:191`），没有断言相邻关系，所以这一组缺陷在 widget 测试里是绿的。矩阵不能靠「再跑一次」变绿，只能修。

## What Changes

- **首屏**：把「本场控制」（防剧透三档）放进首屏，与事实状态同屏可见；1280×745 与 1280×898 两个视口都不需要滚动即可看到档位与「结束本场」。
- **语义与焦点顺序**：房间页语义顺序统一为 比赛标题与事实 → 本场控制（含档位与声音入口）→ 呈现方式 → 状态说明 → 对话 → 舞台 → 输入；Tab 顺序与视觉顺序都跟着对齐。
- **焦点遍历**：Enter 生效后按 Tab 继续前进到相邻控件，不回到上一组之前。
- **语义可达性（执行中发现）**：档位、呈现方式、声音三组控件的语义节点只有标签、没有动作，`excludeSemantics` 把子控件的 tap 一起丢了，浏览器里 `tabindex` 为空，键盘根本进不去。改为在这层语义节点上挂 `onTap` 与 `focusable: true`。
- **焦点可见**：焦点态改为独立描边环，不只靠底色变化。
- **验收方法**：`docs/acceptance/CP6-web-manual-check.md` 第 7 步（字号 200%）人工缩放优先，自动化可用等价视口（CSS 像素减半 + DPR 2）但必须写明方法；第 5 步写明需以 `VOICE_CAPABILITY=local` 启动 gateway 才可判，默认关闭时记「不适用」而不是「未通过」。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `accessible-room`：把「首屏可见档位」「Tab 与语义顺序一致且含相邻关系」「焦点环形态」写成可判定的验收条件；现有 `web-matrix` 规格不变。

## Impact

- 代码：`apps/companion_client/lib/main.dart`（房间页布局顺序与更正说明位置）、`lib/match_room/control_surface.dart`、`lib/match_room/presentation_picker.dart`（焦点环与语义动作）、新增 `lib/accessibility/focus_ring.dart`；测试新增 `test/room_first_screen_test.dart`、`test/focus_ring_test.dart`。
- 文档：`docs/acceptance/CP6-web-manual-check.md` 的第 5、7 步口径；`scripts/web-matrix.ps1` 生成的格模板文案同步（只改模板文字，不改脚本逻辑）。
- 规格：`openspec/specs/accessible-room/spec.md` 的验收条件表述（归档时同步）。
- **不改**：任何事实域对象、`fact_revisions`、删除与撤回路径、`VOICE_CAPABILITY` 默认值（仍为 `off`）、任何 `FEATURE_*`。
- 重跑成本：修完后需重新构建 web 产物与 macOS 交接包，在 Mac 上把两格八步再走一遍并回填。

## 失败与回退

- 若首屏放不下三档（例如必须牺牲事实可见性），停止并把问题卡交回：宁可保持「档位需滚动」也不许把事实挤出首屏，事实优先于控制。
- 回退方法：本变更为单文件 UI 与测试改动，`git revert` 后重建交接包即可；不涉及数据迁移。
