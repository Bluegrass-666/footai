# S2 契约起点验收证据

- 生成时间：2026-11-26
- 工作区：`football-companion`（相对仓库名）
- 执行者：施工方（AI 协作）

## 1. 契约校验

```
[PASS] OpenAPI 文件存在 / 声明 3.x / info.version 存在
[PASS] 三个健康端点路径                          /healthz / /readyz / /version
[PASS] 统一错误结构 Error                        components.schemas.Error
[PASS] 九个事件齐全                              9/9
[PASS] 每个事件含用户后果与附带状态              四列齐全
[PASS] 16 条契约术语齐全                         16/16
[PASS] 每条术语含"不是什么"                      四列齐全
结果：通过 11 / 失败 0      退出码 0
```

## 2. 服务巡检

```
[PASS] gateway    :8080  health=ok  ready=ready  version=0.1.0-dev
[PASS] facts      :8081  health=ok  ready=ready  version=0.1.0-dev
[PASS] companion  :8082  health=ok  ready=ready  version=0.1.0-dev
[PASS] realtime   :8083  health=ok  ready=ready  version=0.1.0-dev
[PASS] privacy    :8084  health=ok  ready=ready  version=0.1.0-dev
[PASS] director   :8085  health=ok  ready=ready  version=0.1.0-dev
结果：通过 6 / 未通过 0      退出码 0
```

## 3. 依赖故障分离（停掉 postgres）

```
healthz: {"service":"gateway","status":"ok"}          → 200
readyz : {"checks":[{"name":"postgres","ok":false,"latency_ms":6},
                    {"name":"redis","ok":true,"latency_ms":6}],
          "ready":false,"service":"gateway"}          → 503
version: {"app_env":"local","contract_version":"0.1.0",
          "features":{"feature_cross_match_memory":false,
                      "feature_live2d_high_intensity":false,
                      "feature_post_match_notifications":false,
                      "feature_proactive_companion":false,
                      "feature_research_recruitment":false,
                      "feature_voice_transcript_retention":false},
          "service":"gateway","version":"0.1.0-dev"}
```

## 4. 配置校验（三项均退出码 2）

| 输入 | 输出 |
|---|---|
| `APP_ENV` 未设置 | `配置错误: APP_ENV 未设置，允许值: local / staging / production` |
| `APP_ENV=staging` + 占位值 | `配置错误: FACTS_PROVIDER_BASE_URL="https://facts.example.invalid" 是占位值，非 local 环境拒绝启动` |
| `FEATURE_CROSS_MATCH_MEMORY=yes-please` | `配置错误: ... 不是布尔值，允许: true/false/1/0/yes/no` |

## 5. 用户端

| 检查 | 结果 |
|---|---|
| `flutter analyze` | No issues found |
| `flutter test` | 1 passed（横幅、版本、按钮存在；未点击前状态为"尚未检查"，证明不自动联网） |
| `flutter build web --release` | 退出码 0，32 秒，产物 39.7 MB |
| 平台目标 | 仅 web（决策 D3 + 负责人指示） |

## 6. 未覆盖

- 真实浏览器中的人工走查（组件测试覆盖了结构，样式与断网提示未目视确认）。
- 用户端与后端的实际联调（页面默认请求 `http://127.0.0.1:8080/healthz`，尚未在浏览器内点击验证）。
- android / ios / windows 目标未生成、未验证。
