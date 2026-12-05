"""本地合成引擎：把定稿文字合成成 WAV。

约束（CP3b 设计）：
  - 模型常驻；引擎只接受已定稿文本，不保存文本或音频；
  - 单次合成有硬超时（默认 12 秒，与合成服务的硬超时对齐）；
  - 音色嵌入按参考音指纹缓存，文件被替换自动重建；
  - 并发上限默认 2，忙时最多等 500ms 后拒绝，不排队雪崩。

环境变量：
  TTS_COSYVOICE_REPO    CosyVoice 仓库根目录（含 cosyvoice/ 与 third_party/Matcha-TTS）
  TTS_ENGINE_MODEL_DIR  模型目录（cosyvoice3.yaml 所在）
  TTS_ENGINE_PROMPT_WAV 参考音 wav
  TTS_ENGINE_PROMPT_TEXT 参考音对应文本（CosyVoice3 需带 <|endofprompt|> 前缀）
  TTS_ENGINE_TIMEOUT_MS 单次合成超时，默认 12000
  TTS_ENGINE_CONCURRENCY 并发上限，默认 2（本轮两路语音；8G 卡上并发 2 会互相拖慢）
"""
import io
import os
import sys
import threading
from concurrent.futures import ThreadPoolExecutor, TimeoutError as FutureTimeout

import numpy as np
import soundfile as sf
import torch
from fastapi import FastAPI, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel

from embedding_cache import EmbeddingCache, voice_key

REPO = os.environ.get("TTS_COSYVOICE_REPO", "").strip()
MODEL_DIR = os.environ.get("TTS_ENGINE_MODEL_DIR", "").strip()
PROMPT_WAV = os.environ.get("TTS_ENGINE_PROMPT_WAV", "").strip()
PROMPT_TEXT = os.environ.get("TTS_ENGINE_PROMPT_TEXT", "").strip()
TIMEOUT_S = int(os.environ.get("TTS_ENGINE_TIMEOUT_MS", "12000")) / 1000.0
CONCURRENCY = max(1, int(os.environ.get("TTS_ENGINE_CONCURRENCY", "2")))

missing = [name for name, value in (
    ("TTS_COSYVOICE_REPO", REPO),
    ("TTS_ENGINE_MODEL_DIR", MODEL_DIR),
    ("TTS_ENGINE_PROMPT_WAV", PROMPT_WAV),
    ("TTS_ENGINE_PROMPT_TEXT", PROMPT_TEXT),
) if not value]
if missing:
    sys.stderr.write("缺少环境变量: %s\n" % ", ".join(missing))
    raise SystemExit(2)

sys.path.insert(0, REPO)
sys.path.append(os.path.join(REPO, "third_party", "Matcha-TTS"))

from cosyvoice.cli.cosyvoice import AutoModel  # noqa: E402

SPK_ID = "companion-default"
cache = EmbeddingCache()
_load_lock = threading.Lock()


def _load() -> None:
    global cv
    with _load_lock:
        cv = AutoModel(model_dir=MODEL_DIR)
        key = voice_key(PROMPT_WAV)

        def build() -> str:
            cv.add_zero_shot_spk(PROMPT_TEXT, PROMPT_WAV, SPK_ID)
            return SPK_ID

        cache.get_or_build(key, build)


cv = None
_load()

# 冷启动后的第一次推理包含 CUDA 初始化与算子选择，用一次热身把它移出计时范围。
for _text in ("热身一句，不算成绩。", "第二句热身，把算子选型也跑完。") :
    for _ in cv.inference_zero_shot(_text, "", "", zero_shot_spk_id=SPK_ID):
        pass

# 并发上限由 TTS_ENGINE_CONCURRENCY 决定（默认 2 = 两路语音）。
# 忙时最多等 500ms 后拒绝，不排队雪崩。
busy = threading.Semaphore(CONCURRENCY)
pool = ThreadPoolExecutor(max_workers=CONCURRENCY)
app = FastAPI(title="companion tts engine")


class SynthRequest(BaseModel):
    text: str
    max_duration_ms: int = 15000


def _infer(text: str) -> tuple[bytes, int]:
    chunks = [j["tts_speech"] for j in cv.inference_zero_shot(text, "", "", zero_shot_spk_id=SPK_ID)]
    if not chunks:
        raise RuntimeError("引擎没有产出音频")
    audio = torch.cat(chunks, dim=1) if len(chunks) > 1 else chunks[0]
    samples = audio.shape[-1]
    duration_ms = int(round(samples / cv.sample_rate * 1000))
    pcm = audio.squeeze(0).detach().cpu().numpy().astype(np.float32)
    buf = io.BytesIO()
    sf.write(buf, pcm, cv.sample_rate, format="WAV", subtype="PCM_16")
    return buf.getvalue(), duration_ms


@app.get("/healthz")
def healthz() -> dict:
    return {
        "status": "ok",
        "model": os.path.basename(os.path.normpath(MODEL_DIR)),
        "prompt": os.path.basename(PROMPT_WAV),
        "cache_entries": len(cache),
        "cache_builds": cache.builds,
        "concurrency": CONCURRENCY,
    }


@app.post("/synthesize")
def synthesize(req: SynthRequest) -> Response:
    text = req.text.strip()
    if not text:
        raise HTTPException(status_code=400, detail="empty_text")
    # 忙的时候最多等 500ms：不排队雪崩，也不一撞就失败。
    if not busy.acquire(timeout=0.5):
        raise HTTPException(status_code=503, detail="engine_busy")

    def run() -> tuple[bytes, int]:
        try:
            return _infer(text)
        finally:
            busy.release()

    future = pool.submit(run)
    try:
        wav, duration_ms = future.result(timeout=TIMEOUT_S)
    except FutureTimeout:
        sys.stderr.write("合成超时，放弃本次请求（工作位仍占用，新请求会被拒绝）\n")
        raise HTTPException(status_code=504, detail="engine_timeout")
    except Exception as exc:  # noqa: BLE001
        sys.stderr.write("合成失败: %s\n" % exc)
        raise HTTPException(status_code=500, detail="engine_failed")
    return Response(
        content=wav,
        media_type="audio/wav",
        headers={"X-Duration-Ms": str(duration_ms), "Cache-Control": "no-store"},
    )
