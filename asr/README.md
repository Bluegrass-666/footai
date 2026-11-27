# asr — 本地识别引擎

把语音转成文字的常驻进程。**音频不出本机、不落盘、不用于训练。**

## 为什么独立成进程

模型常驻内存约 2 G，加载需要几十秒。放进 Go 服务里会引入 cgo 与 Python 运行时；每次请求起进程又会被加载时间拖死。所以做成独立进程，`services/voice` 通过本机 HTTP 调用，超时就降级。

## 组成

| 文件 | 作用 |
|---|---|
| `engine.py` | HTTP 服务：健康检查、会话、分块识别、封口终稿 |
| `start.ps1` | 启动脚本：检查环境与磁盘、设置缓存目录与端口 |
| `requirements.txt` | Python 依赖（含版本） |

## 模型分工

- **流式小模型**（`paraformer-zh-streaming`）：边说边出字。首字约 1.8 秒，每 0.6 秒块耗时约 90 毫秒。它只用于显示，不当结论。
- **大模型**（`paraformer-zh`）：封口后出终稿，携带本场热词。同一段 35.8 秒录音：错字率 0.036，十个术语命中 9 个，耗时 1.4 秒。

## 接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/health` | 就绪状态、模型标识、缓存目录、会话数 |
| POST | `/session` | 开一个识别会话，返回 `session_id` |
| POST | `/session/{id}/chunk` | body: `{"audio_b64": "...", "is_final": false}`，返回增量与累计文字 |
| POST | `/session/{id}/final` | body: `{"hotwords": ["姆巴佩", "越位"]}`，返回终稿 |
| DELETE | `/session/{id}` | 取消并销毁会话 |

音频格式固定：单声道 16 kHz、16 位有符号、小端。

## 启动

```powershell
# 首次：建环境（PyPI 直连太慢，必须走镜像）
python -m venv D:\workspace\asr-venv
D:\workspace\asr-venv\Scripts\python.exe -m pip install -r asr\requirements.txt -i https://pypi.tuna.tsinghua.edu.cn/simple

# 之后
pwsh asr\start.ps1
```

模型缓存在 `D:\modelscope-cache`，约 2.7 G，不占系统盘。

## 已知边界

- 「边裁」在加词后仍可能被认成「边才」；终稿在界面里必须可编辑。
- 尾部静音不裁会让流式模型自编内容，引擎已按能量门裁掉。
- 文字层模糊纠错会误伤（把「已经」改成「补时」），因此不启用。
