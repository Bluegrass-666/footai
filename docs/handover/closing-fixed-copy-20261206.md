# 巴黎 vs 阿森纳：终场结语改为固定文案（2026-12-06）

## 决定

演示场 `ucl2026-final-psg-ars` 的终场结语不再由模型生成，固定为：

> 终场哨响，阿森纳对阵巴黎圣日耳曼的较量落下帷幕。常规时间两队难分高下，比赛拖入点球大战。几番惊心动魄的主罚之后，巴黎顶住压力取胜，阿森纳遗憾离场。

其他场次不受影响，仍走回放解说模型 / 模板。

## 实现

- 新增 `REPLAY_CLOSING_COPY`：`match_id → 文案` 的 JSON 对象，非法 JSON 拒绝启动。
- director 在「最后 5 分钟预热」和「终场投递」两条路径都优先使用固定文案；
  文案没有「终场哨响」前缀时自动补齐（客户端靠该前缀识别终场）。
- 预热语音与终场文字使用同一字符串，缓存仍然命中。
- 日志只记 `matches=<数量>`，不打印文案。

## 口径提醒

固定文案不经事实门禁审校。这句话里的「点球大战、巴黎取胜」是真实赛果，
但**点球大战不在事实账本里**（账本只到 120 分钟的 1:1）。这是演示用的作者文案，
不是由事实域推导出来的结论；换场次或换文案时仍需人工确认不写未确认内容。

## 部署

1. 交叉编译 director（linux/amd64），替换 `/hy-tmp/fc/bin/director`，旧版备份为 `bin.bak-223/director`。
2. `/hy-tmp/fc/.env.staging` 增加：
   `REPLAY_CLOSING_COPY='{"ucl2026-final-psg-ars":"终场哨响，……"}'`
3. 重启 director（只影响投递与解说，网页不断）。
4. 日志出现 `终场固定结语已配置 matches=1`。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/config/... ./services/director/...` | 全绿 |
| 新增 `TestReplayClosingCopyParsed` / `Invalid` | 合法 JSON 可加载，非法 JSON 拒绝启动 |
| 新增 `TestFixedClosingCopy` | 缺前缀自动补齐，已有前缀原样保留，未配置场次不命中 |

## 未验证 / 回退

- 尚未在 staging 跑完整回放听这句结语；部署后需进 `ucl2026-final-psg-ars` 跑一次到终场确认文字与语音。
- 回退：删掉 `.env.staging` 里的 `REPLAY_CLOSING_COPY` 行并重启 director，回到模型/模板。
