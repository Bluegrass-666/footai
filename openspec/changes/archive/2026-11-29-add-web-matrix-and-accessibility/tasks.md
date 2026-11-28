# Tasks

## 1. 语义结构

- [x] 1.1 新建 `lib/accessibility/semantic_order.dart`：六段阅读顺序常量（事实 → 控制 → 状态 → 对话 → 舞台 → 输入）与对应的语义容器封装；验证：单测断言顺序表与容器标签
- [x] 1.2 房间页按六段包裹内容，舞台段排在对话之后且不获取初始焦点；验证：widget 测试断言语义顺序
- [x] 1.3 装饰与纯视觉节点加 `ExcludeSemantics`（舞台占位、背景、图标）；验证：widget 测试断言语义树不含无意义节点
- [x] 1.4 每个控件补 `semanticLabel` 与当前状态（防剧透档位、呈现方式、声音入口、语音入口、结束、删除、重新获取、更正关闭）；验证：widget 测试逐控件断言 label 含状态词

## 2. 播报

- [x] 2.1 新建 `lib/accessibility/announcer.dart`：五类白名单、同类 3 秒合并、队列上限 2、低优先级丢弃；验证：单测（合并、限流、丢弃）
- [x] 2.2 接入五类真实发射点：更正说明出现、控制写入成功、语音开始/停止、会话结束、进入 D2/D3；验证：widget/单测断言只在这五处播报
- [x] 2.3 轮询刷新不产生播报；同一消息不重复；验证：单测（连续同版本轮询零播报）

## 3. 焦点与键盘

- [x] 3.1 可交互控件纳入 `FocusTraversalGroup`，Tab 顺序与语义顺序一致；验证：widget 测试用 `sendKeyEvent` 走一遍并断言焦点顺序
- [x] 3.2 焦点环可见且不依赖 hover（主题 `focusColor` + `FocusableActionDetector.highlightMode`）；验证：widget 测试断言 `highlightMode` 与焦点纹理存在
- [x] 3.3 舞台出现/更新不改变当前焦点；验证：widget 测试（先聚焦控制再让舞台可见，断言焦点不变）
- [x] 3.4 Enter 能触发当前焦点控件；验证：widget 测试（Tab 到"结束本场"并 Enter，断言进入确认或结束路径）

## 4. 字号与低刺激

- [x] 4.1 200% 字号、360×640 下事实、防剧透、呈现方式、声音入口与结束仍可见可操作；内容重排为滚动而非截断；验证：widget 测试（`textScaler: 2.0`，`getRect` 断言在视口内）
- [x] 4.2 减少动效（系统或本场选择）时无持续动画；验证：widget/单测断言舞台不渲染动效组件
- [x] 4.3 颜色不单独表达状态：更正、错误、降级各有文字与语义标签；验证：widget 测试

## 5. Web 矩阵与证据

- [x] 5.1 新建 `scripts/web-matrix.ps1`：构建 web、起本地静态服务、跑确定性无障碍测试、输出四格清单文件；缺件时退出码 2；**不宣称任何格通过**；验证：`-Platform all` 返回 0 且清单四格均为"待执行/未验证"
- [x] 5.2 新建 `docs/acceptance/CP6-web-manual-check.md`：四格步骤清单（进入、读事实、切档位、切呈现、开关声音、键盘走一遍、200% 字号、结束），每步一行结论栏
- [x] 5.3 新建 `docs/acceptance/CP6-web-<platform>-<date>.md` 模板与首份报告：本机两格写"待执行/未验证"，macOS 两格写"未验证（需负责人 Mac）"
- [x] 5.4 V1–V15 归属表写进报告：每条映射到 w 编号、矩阵格或确定性测试；验证：报告内 15 条齐全、无空白
- [x] 5.5 `acceptance.ps1` 的 `ValidateSet` 增 `CP6d`，接上 `web-matrix.ps1` 与客户端全量测试；CP6d 段必须连 w1–w15 回归；验证：`acceptance.ps1 -Stage CP6d` 返回 0
- [x] 5.6 回归：`-Stage CP6a`、`-Stage CP6b`、`-Stage CP6c`、`-Stage CP5a`、`-Stage F5` 仍全绿；验证：报告通过
- [x] 5.7 写 `docs/handover/CP6d.md`：用户结果、改动文件、命令与结果、未解决风险（含四格未执行的诚实结论、真实阅读器未验证）、回退方法

## Workflow follow-up

- 归档前跑 `openspec validate add-web-matrix-and-accessibility`，再用 `/opsx:archive` 并入 `openspec/specs/accessible-room` 与 `openspec/specs/web-matrix`。
- 归档提交命名示例：「键盘与读屏也能把这场看完」。
- CP6a–CP6d 放行后，53 号阶段结论只证明"任何端上都能不看角色、不听声音、不给麦克风把事实、保护、静音与结束做完"；用户价值与生产可靠性不在其中。
