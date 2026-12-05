# 回放事件解说交付（2026-12-05）

变更：`openspec/changes/add-replay-commentary`。

## 用户结果

点「点击回放」后自动解说：每个已确认事件在黑框出现一句解说并念出来；主队进球分享喜悦，
客队进球安慰「别灰心，还能追」；同一事件两次生成不同；模型不可用时降级仍播报。

## 实现要点

- 开关 `REPLAY_COMMENTARY`（默认 false），与 `FEATURE_*` 无关；点回放即授权。
- director 复用既有 delivery 通道，事件到达时调 companion `POST /v1/commentary`；
  回放场景给 eligibility 一个已知前沿（`from_session`, now），避免 strict 模式下
  `frontier_unknown` 被抑制。
- companion：800ms 超时、温度 0.95、按事件键轮换角度；失败用确定性文案（区分主客队）。
- 客户端：点击回放后才开始轮询投递；解说显示在黑框第二行，与语音同一句；仅文字只显示。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./services/companion/... ./services/director/...` | 全绿 |
| `flutter test` | 223 项全过 |
| staging：同一进球两次生成 | 「萨拉赫这球进得太漂亮了，我们领先了！」/「萨拉赫这脚太漂亮了，咱们先下一城，开心！」（均 `source=model`） |
| staging：客队进球 | 「别灰心，B费这一脚扳平了，咱们还有时间再进一个。」 |
| staging：回放中投递 | 检索到 5 条解说投递（进球、黄牌、补时） |
| 降级 | 无模型/超时返回 `source=fallback`，仍区分主客队 |

## 部署状态

- companion / director 已换新二进制，备份 `/hy-tmp/fc/bin.bak-commentary`
- `.env.staging` 已加 `REPLAY_COMMENTARY=true`
- 前端已发版（SW `1636941049`）

## 风险

- 用「有新事件」判定回放中；接真实赛事流前必须改成显式回放模式。
- 解说可能偶发措辞与当前态势略有出入（只用公开事实生成，不读未来）。
- 每事件一次模型调用；失败即降级，不重试。
