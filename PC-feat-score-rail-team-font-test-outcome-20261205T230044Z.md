# QA 结果：本场房间（本地栈）— 2026-12-06

- 目标：http://127.0.0.1:5173/（本地六服务 + Flutter Web 构建产物）
- 分支：feat/score-rail-team-font；Commit：d6ddb7a（应用代码 478e27e）
- 健康分：99/100（Performance 未测）
- 结论：核心界面与新增弹窗全部通过；1 个中等 UX 问题待修。

## 问题

- ISSUE-001（medium / ux）：回答出现后底部面板内容溢出，回答末行被视口截断，麦克风入口被推到折叠线下。需在面板内滚动。
  - 证据：`.gstack/tmp/qa-reports/run-20261205T225527Z/browser/screenshots/013-ask-answer.jpg`

## 已通过

- 列表 → 进入前确认 → 房间
- 三条横杠 →「更换」菜单
- 更换人物（球衣徽标、角色列表、绿勾）
- 更换舞台（深大足球场 / 演播室，缩略图、绿勾），选中后背景即时切换
- 本场操作（结束本场 / 返回比赛列表 / 取消）
- 文字提问 → 回答
- 结束本场 → 本场收束弹窗
- 375×812 下的更换菜单与角色选择

## 环境限制（未验证）

- 语音 8086、TTS 8087 未启动；问答应答只走文字。
- FEATURE_REALTIME=false、REPLAY_ADMIN_ENABLED 未设置：实时通道与回放未验证，404 属受控降级。
- 移动宽度未重复提问与结束回合。

## 产物

- 报告：`.gstack/tmp/qa-reports/run-20261205T225527Z/qa-report-localhost-2026-12-06.md`
- 截图：同目录 `browser/screenshots/`（16 张）
- 基线：同目录 `browser/baseline.json`
