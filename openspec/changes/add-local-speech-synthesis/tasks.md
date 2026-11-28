# Tasks

## 1. 本地引擎（Python）

- [x] 1.1 新建 `services/tts/engine/`：FastAPI 服务，`POST /synthesize` 接收定稿文本与参考音标识，返回 wav 字节；`GET /healthz` 报告模型与缓存状态；验证：本地起服务后 `curl /healthz` 返回 200 且含模型名。
- [x] 1.2 模型加载与常驻：按 `TTS_ENGINE_MODEL_DIR` 加载 `Fun-CosyVoice3-0.5B`，加载失败直接退出并打印原因；验证：故意给错路径时进程以非零码退出。
- [x] 1.3 音色嵌入缓存：参考音按「绝对路径 + 大小 + mtime」缓存；命中时不重算；验证：单测断言第二次请求不触发 frontend 特征计算。
- [x] 1.4 引擎内硬超时与并发上限：单次合成超过 2.8 秒放弃，并发上限 2；验证：注入慢合成，断言超时返回而非挂住。
- [x] 1.5 启动脚本与依赖清单：`requirements.txt`（含 torch 覆盖说明）、`run.ps1`、README 四段；验证：照 README 从零启动一次成功。

## 2. Go 侧 local 模式

- [x] 2.1 `synth.New(ModeLocal)` 返回 HTTP 客户端实现，不再拒绝启动；验证：单测断言 `local` 构造成功、`off` 返回 nil。
- [x] 2.2 客户端实现 `Synthesize`：调用引擎、3 秒超时、错误映射（超时 → `ErrTimeout`，其余 → `ErrFailed`）；验证：假引擎单测覆盖成功、超时、500、连接失败四条。
- [x] 2.3 `TTS_MODE=local` 时 `TTS_ENGINE_URL` 必填，缺失拒绝启动（退出码 2）；验证：单测或启动探测。
- [x] 2.4 `/readyz` 的 `model` 项在 `local` 模式下探测引擎健康；`stub`/`off` 不探；验证：停掉引擎后 `readyz` 503 且列出 `model`。
- [x] 2.5 引擎失败路径：连续失败三次本场转无声的行为与既有逻辑一致；验证：复用 `TestSynthesisFailuresDegradeSession` 思路补一条 local 用例。

## 3. 服务内端到端复测

- [x] 3.1 扩展 `scripts/companion-tts-scenario.ps1`，新增 `ct7`：对 `POST /v1/speech` 到音频可读的端到端计时（HTTP、队列、引擎全链路）；回合级「文字到 audio.ready」因 `text_only` 未开不在本变更内；验证：单次运行输出毫秒数。
- [x] 3.2 连测 10 次，产出 `docs/acceptance/CP3-latency-e2e-YYYYMMDD.md`（机器、模型、音色来源、10 次原始耗时、p50）；验证：报告存在且含 10 行数据。
- [x] 3.3 未通过即回退：脚本在 p50 > 3000ms 时提示把 `TTS_MODE` 设回 `stub`；验证：模拟超标时脚本退出码非 0。
- [x] 3.4 `acceptance.ps1 -Stage CP3` 接入 ct7，报告包含端到端结论；验证：阶段门禁通过且报告含该项。

## 4. 收尾

- [x] 4.1 `.env.example` 增加 `TTS_ENGINE_URL` 与 `TTS_ENGINE_MODEL_DIR`，默认留空且 `TTS_MODE=off`；验证：`check-defaults` 阻断 0。
- [x] 4.2 更新 `services/tts/README.md` 与根 `README.md`：`local` 模式如何起、引擎在哪、失败如何回退；验证：按 README 能复现一次合成。
- [x] 4.3 在问题卡补一条：引擎接入后的实测与剩余阻塞（音色授权、`text_only` 未开）；验证：文档有对应小节。
