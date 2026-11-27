"""引擎冒烟测试：起会话 → 分块送音频 → 封口取终稿。

用法：python asr/smoke_test.py <wav 路径> [hotwords 逗号分隔]
退出码：0 = 通过；1 = 失败。
"""
from __future__ import annotations

import base64
import json
import sys
import time
import urllib.request
import wave

BASE = "http://127.0.0.1:8090"
CHUNK_BYTES = 9600 * 2  # 600 毫秒 × 16 kHz × 2 字节


def post(path: str, payload: dict) -> dict:
    req = urllib.request.Request(
        BASE + path,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def get(path: str) -> dict:
    with urllib.request.urlopen(BASE + path, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: python asr/smoke_test.py <wav> [热词,逗号分隔]")
        return 1
    wav_path = sys.argv[1]
    hotwords = sys.argv[2].split(",") if len(sys.argv) > 2 else []

    health = get("/health")
    print("HEALTH", health.get("status"), health.get("models", {}).get("final"))
    if health.get("status") != "ready":
        print("FAIL 引擎未就绪:", health.get("error"))
        return 1

    with wave.open(wav_path) as f:
        if f.getframerate() != 16000 or f.getnchannels() != 1:
            print("FAIL 需要 16k 单声道 wav")
            return 1
        raw = f.readframes(f.getnframes())

    session = post("/session", {})
    sid = session["session_id"]
    print("SESSION", sid)

    first_partial_at = None
    accumulated = ""
    started = time.time()
    for offset in range(0, len(raw), CHUNK_BYTES):
        chunk = raw[offset:offset + CHUNK_BYTES]
        is_final_chunk = offset + CHUNK_BYTES >= len(raw)
        res = post(f"/session/{sid}/chunk", {
            "audio_b64": base64.b64encode(chunk).decode("ascii"),
            "is_final": is_final_chunk,
        })
        if res.get("text") and first_partial_at is None:
            first_partial_at = offset / 2 / 16000
        accumulated = res.get("text", accumulated)

    final = post(f"/session/{sid}/final", {"hotwords": hotwords})
    total = time.time() - started
    print("FIRST_PARTIAL_SEC", first_partial_at)
    print("PARTIAL_TEXT", accumulated)
    print("FINAL_TEXT", final.get("text"))
    print("FINAL_ELAPSED_MS", final.get("elapsed_ms"))
    print("TOTAL_SEC", round(total, 2))
    print("HOTWORD_COUNT", final.get("hotword_count"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
