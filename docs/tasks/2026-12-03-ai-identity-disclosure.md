# 任务契约：AI 身份说明

> 依据：`00-产品全貌 §7.1`（进入时明确告知是 AI 数字球友）、`§6.2 红线 1`（不声称人类身份）、`23/27` 角色表达边界。

## 1. 任务名称

**ID-1：AI 身份说明入口**

## 2. 用户结果

用户在选比赛和进入本场前，能直接看到「这是 AI 数字球友，不是真人；只按已确认事实回答」；进入房间后仍有一行常驻说明，不必翻协议或猜。

## 3. 为什么现在做

客户端目前没有任何 AI 身份文案（只有「本机开发环境 · 演示数据」横幅）。这是产品红线与 MVP 第 1 条，且实现成本最低、演示收益直接。

## 4. 允许改动的模块

| 模块 | 改动 |
|---|---|
| `apps/companion_client/lib/identity/ai_identity_notice.dart`（新建） | 共用的身份说明组件（标题 + 两行说明），只用文字 |
| `apps/companion_client/lib/main.dart` | 比赛列表页、进入前确认页、房间页各插入一处 |
| `apps/companion_client/test/ai_identity_test.dart`（新建） | 三处可见性、读屏文本、共享显示仍显示 |
| `docs/handover/` | 交付记录 |

## 5. 明确禁止

- 修改后端、契约、事实域、companion、director、voice、tts
- 改用图片、图标或动画表达身份
- 把说明藏进折叠区、弹窗关闭后再也看不到、或只在首次显示后依赖本地存储
- 声称「像真人」、给角色人类身份或情感需求
- 新增依赖、新增用户数据或本地持久化

## 6. 输入事实与不确定项

- 现有进入前确认页已有「本场模式 / 事实状态 / 退出权」，身份说明放在其上方或紧随标题。
- 共享显示模式也应显示身份说明：它不是私人资料，且隐瞒身份违反红线。
- 文案不承诺能力：不说「什么都知道」，明确「不确定会说明」。

## 7. 状态与合同变化

无后端与合同变化；纯客户端静态文案与组件，不读写任何服务。

## 8. 可访问与隐私要求

- 纯文字，读屏可读；不做图标唯一表达。
- 不新增个人数据、不写本地存储。
- 文案不使用排他、依赖或拟人化表达。

## 9. 验收情境

| # | 情境 | 期望 |
|---|---|---|
| I1 | 比赛列表 | 进入前能看到「AI 数字球友，不是真人」 |
| I2 | 进入前确认 | 同一说明完整可见，含「只按已确认事实回答」与「不确定会说明」 |
| I3 | 房间页 | 常驻一行身份说明，滚动与舞台出现后仍在 |
| I4 | 共享显示 | 身份说明仍显示，不因共享模式隐藏 |
| I5 | 读屏 | 说明作为普通文本被读出，不只靠视觉 |
| I6 | 无副作用 | 不发起请求、不写存储 |

## 10. 失败、取消与回退

- 纯静态组件，无失败路径。
- 回退：删除组件与三处插入点即可。

## 11. 本地运行命令

```powershell
cd apps/companion_client
flutter analyze
flutter test
flutter build web --release --dart-define=FACTS_BASE_URL=https://{{DEMO_HOST}}:8443/facts --dart-define=GATEWAY_BASE_URL=https://{{DEMO_HOST}}:8443/gw --dart-define=PRIVACY_BASE_URL=https://{{DEMO_HOST}}:8443/privacy --dart-define=VOICE_BASE_URL=https://{{DEMO_HOST}}:8443/voice --dart-define=COMPANION_BASE_URL=https://{{DEMO_HOST}}:8443/companion --dart-define=DIRECTOR_BASE_URL=https://{{DEMO_HOST}}:8443/director --dart-define=TTS_BASE_URL=https://{{DEMO_HOST}}:8443/tts --dart-define=REALTIME_BASE_URL=wss://{{DEMO_HOST}}:8443/realtime
```

## 12. 交付物

- 身份说明组件、三处插入点、widget 测试
- `flutter analyze` / `flutter test` 结果
- 构建与部署记录

## 13. 停止条件

- 需要改后端或新增用户数据
- 需要图标/图片/动画表达身份
- 需要改变共享显示或无障碍顺序
- 任一门禁失败
