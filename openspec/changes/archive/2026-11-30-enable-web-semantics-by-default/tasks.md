# Tasks

## 1. 修复

- [x] 1.1 `main()` 里在 `kIsWeb` 时先 `WidgetsFlutterBinding.ensureInitialized()`，再 `SemanticsBinding.instance.ensureSemantics()`，handle 常驻；验证：`flutter analyze` 无问题，web 构建成功。
- [x] 1.2 确认没有把其它平台带进去；验证：非 web 分支不执行该初始化。
- [x] 1.3 修掉首版引入的启动崩溃（binding 未初始化就访问 `SemanticsBinding.instance`，页面白屏 + `Null check operator used on a null value`）；验证：刷新后页面正常，控制台无报错。

## 2. 验证

- [x] 2.1 自动化：Playwright 打开页面不做任何操作，`flt-semantics` 节点数从 0 变为 22；验证：`%TEMP%\cp6-driver` 下的探测输出。
- [x] 2.2 真人：负责人用 NVDA 2026.3 打开刷新后的页面，9/10/11 三步通过（从头读、逐个控件的念法、静置不被打断）；验证：`docs/acceptance/CP6-screen-reader-check.md`。
- [x] 2.3 第 12 步（降级只播一次）：带 session 直接开房间，在 `aria-live` 挂观察器，停 facts 造降级；只出现一次「网络不稳，已收起角色画面与自动声音；事实与文字照常更新。」先用切档位验证过抓法有效（「防剧透档位已切换为平衡陪看」）。

## 3. 回归护栏

- [ ] 3.1 给「语义树默认开启」加一条可自动跑的检查（例如构建后探测 `flt-semantics` 非空），避免以后被加回来的条件编译悄悄关掉。
