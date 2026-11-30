# Proposal

## Why

2026-11-30 用 NVDA 2026.3 走屏幕阅读器四步时发现：房间页在浏览器里默认不生成语义树。Flutter web 只放一个 1×1、位于 (-1,-1)、`tabindex=0` 却会被 `flutter-view` 抢走焦点的「Enable accessibility」按钮，等读屏用户自己找到它再激活。

实测结果：NVDA 进房间后念不出任何内容；鼠标悬停不念（读屏本来也不该响应悬停），Tab 首次落在 `flutter-view` 上，那个隐藏按钮 Tab 到不了、也点不着。也就是说，一个读屏用户在没有任何视觉提示的情况下，被挡在门外，且没有任何补救路径。

`accessible-room` 的承诺是"不用角色、不听声音也能把事做完"。连页面都读不出来，这条承诺不成立。

## What Changes

- Web 端在 `main()` 里显式开启语义树：`WidgetsFlutterBinding.ensureInitialized()` 之后调用 `SemanticsBinding.instance.ensureSemantics()`，并把返回的 handle 常驻。
- 只对 web 生效（`kIsWeb`），其他平台行为不变。
- 不做的事：不改语义标签、不改播报白名单、不动任何业务逻辑。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `accessible-room`：新增一条 Requirement，要求 Web 端默认开启语义树、读屏进入页面无需先找到并激活隐藏按钮。

## Impact

- 代码：`apps/companion_client/lib/main.dart`（`main()` 与一个常驻 handle）。
- 文档：`docs/acceptance/CP6-screen-reader-check.md` 记录实测结果与取舍。
- 性能：语义树常开有开销。本轮页面规模下未观察到可感知影响；若后续页面变大，再评估按需开启。
- **不改**：任何事实域、删除路径、语音能力默认值、`FEATURE_*`。

## 失败与回退

- 若语义树常开导致可感知卡顿，回退方法是删掉这三行初始化，代价是读屏用户回到"找不到入口"的状态，等于把问题退回去，不能算修复。
- 回退后 `accessible-room` 的新 Requirement 必须同时撤掉，否则规格与实现不一致。
