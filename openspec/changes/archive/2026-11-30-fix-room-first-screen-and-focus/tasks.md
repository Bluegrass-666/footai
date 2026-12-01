# Tasks

## 1. 验收情境先写（对应红线：先写场景再实现）

- [x] 1.1 在 `apps/companion_client/test/` 补场景：进入本场后（1280×745 与 1280×898 两个视口）「严格保护/平衡陪看/快速资讯」与「结束本场」同屏可见，无需滚动；验证：widget 测试在两个视口尺寸下断言三档在首屏内。
- [x] 1.2 补场景：Tab 顺序为 本场控制 → 呈现方式 → 结束；验证：测试断言相邻关系，而不只是非递减。
- [x] 1.3 补场景：Enter 改变选中态后再按 Tab，焦点落在同级下一个控件；验证：测试断言 Enter 前后焦点索引递增且不回到本组之前。

## 2. 首屏与顺序

- [x] 2.1 调整房间页布局，使「本场控制」在事实状态之后、呈现方式之前进入首屏；验证：widget 测试在两个视口断言三档与结束的矩形都在视口内；真浏览器截图留给 5.2 的 Mac 重跑。
- [x] 2.2 不改事实区的位置与内容，事实仍是首屏第一块；验证：首屏仍先出现「暂不可确认」与状态文字。
- [x] 2.3 语义顺序与 Tab 顺序对齐为本场控制 → 呈现方式 → 声音（可用时）→ 结束；验证：`flutter test test/keyboard_test.dart test/accessibility_test.dart` 全绿，1.2 的场景通过。
- [x] 2.4 修正 Enter 后的焦点遍历，按 Tab 顺序前进；验证：1.3 的场景通过。

## 3. 焦点可见

- [x] 3.1 焦点态改为独立描边环，不依赖底色变化；验证：`test/focus_ring_test.dart` 断言聚焦时描边 alpha>0、未聚焦时为透明；四种模式的真浏览器走查截图留给 5.2。
- [ ] 3.2 确认描边在四种呈现模式下都可见（含舞台模式）；验证：四种模式下各截一张聚焦图。

## 4. 验收口径（写清楚哪些不可判）

- [x] 4.1 `docs/acceptance/CP6-web-manual-check.md` 第 5 步注明：需以 `VOICE_CAPABILITY=local` 启动 gateway 才可判；默认关闭时记「不适用」，不记「未通过」。验证：文档含该句与启动命令。
- [x] 4.2 第 7 步（字号 200%）改为人工缩放操作，写明 WebDriver 发 Cmd+= 对 Flutter 画布不生效。验证：文档含人工步骤与预期现象。

## 5. 重跑与收口

- [x] 5.1 重建 web 产物与 macOS 交接包；验证：`D:\cp6-handoff\cp6-macos-handoff-20261130.tar.gz`（49MB），六个 Mach-O 产物，CanvasKit 指向包内；已在 Mac 上执行过。
- [x] 5.2 在 Mac 上重跑 Chrome / Safari 两格八步，回填两份报告（第 5 步按配置记「不适用」，第 7 步人工缩放必须真跑）；验证：两份报告都有浏览器版本、执行时间、逐项结论，结论均为通过（第 6 步真人键盘复核）。
- [x] 5.3 并入 `docs/acceptance/`，四格汇总刷新；验证：`docs/acceptance/CP6-web-matrix-20261130.md` 四格结论与各格报告一致（四格通过）。
- [x] 5.4 门禁：`cd apps/companion_client; flutter analyze`、`flutter test`、`pwsh scripts/web-matrix.ps1 -Platform all -NoServe` 全绿；验证：analyze 无问题、test 180 条通过、matrix 脚本 4/4；`web-matrix.ps1 -NoServe` 不做静态服务检查，服务侧证据来自 Windows 实测。

## 6. 语义可达性（2026-11-30 用真实浏览器执行时发现）

- [x] 6a.1 档位、呈现方式、声音的语义节点补 `onTap` 与 `focusable: true`；验证：Chrome 与 Edge 里这三个控件的语义节点 `tabindex=0` 且有 tap 动作。
- [x] 6a.2 键盘走查：连按 Tab 能依次到 返回 → 三档 → 声音 → 四档呈现方式 → 共享显示 → 资料与偏好 → 文字提问；验证：逐帧截图焦点环跟随（`%TEMP%\cp6-win-shots` 的 `*-s6-tab-*.png`）。
- [x] 6a.3 Windows 两格实测：Chrome 158.0.8127.37 与 Edge 158.0.4370.45 八步通过，报告见 `docs/acceptance/CP6-web-windows-{chrome,edge}-20261130.md`。
- [ ] 6a.4 回归护栏：语义可达性目前只能靠真浏览器走查发现，widget 测试看不到 DOM `tabindex`；后续考虑在矩阵脚本里加一条"关键控件必须可聚焦"的自动检查。

## 7. 范围守卫

- [x] 7.1 确认未改动事实域、删除与撤回路径、`VOICE_CAPABILITY` 默认值与任何 `FEATURE_*`；验证：`git diff --stat` 只含 `apps/companion_client/`、验收文档，以及生成验收清单的 `scripts/web-matrix.ps1` 模板文案。
