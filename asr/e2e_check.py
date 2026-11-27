"""端到端检查：真音频走 voice 服务，量终稿准确率并核对采用链路。

用法：
    python asr/e2e_check.py --audio <wav> --session <会话 id> [--ground-truth <txt>]
    python asr/e2e_check.py --degraded --session <会话 id>

要求：voice 服务（8086）与识别引擎（8090）已启动，数据库可达。
退出码：0 = 通过；1 = 失败；2 = 前置不满足。
"""
from __future__ import annotations

import argparse
import base64
import json
import sys
import threading
import time
import urllib.error
import urllib.request
import wave

VOICE = "http://127.0.0.1:8086"
ENGINE = "http://127.0.0.1:8090"
FRAME_MS = 60
FRAME_BYTES = 16000 * 2 * FRAME_MS // 1000


def post(path: str, payload: dict) -> tuple[int, dict]:
    req = urllib.request.Request(
        VOICE + path, data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.status, json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        body = exc.read().decode()
        try:
            return exc.code, json.loads(body or "{}")
        except json.JSONDecodeError:
            return exc.code, {"raw": body}


def clean(text: str) -> str:
    return "".join(ch for ch in text if ch.strip() and ch not in "，。？！、,.?!“”\"'")


def cer(ground: str, hyp: str) -> float:
    g, h = clean(ground), clean(hyp)
    prev = list(range(len(h) + 1))
    for i, gc in enumerate(g, 1):
        cur = [i]
        for j, hc in enumerate(h, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (gc != hc)))
        prev = cur
    return prev[-1] / max(1, len(g))


def engine_ready() -> bool:
    try:
        with urllib.request.urlopen(ENGINE + "/health", timeout=5) as resp:
            return json.loads(resp.read().decode()).get("status") == "ready"
    except Exception:
        return False


def run_degraded(session: str) -> int:
    """引擎不可用时：回合必须以 failed 结束，且不返回任何编造文字。"""
    op = int(time.time())
    status, body = post("/v1/voice-turns", {"operation_id": f"op_deg_{op}", "session_id": session})
    if status != 201:
        print("FAIL create", status, body)
        return 1
    turn = body["turn_id"]
    post(f"/v1/voice-turns/{turn}/start", {"operation_id": f"op_degs_{op}"})
    post(f"/v1/voice-turns/{turn}/frames", {
        "segment_id": "seg_0001", "sequence": 1, "audio_offset_ms": 0,
        "duration_ms": 60, "format_version": "v1", "capture_state": "speech_active",
        "audio_b64": base64.b64encode(b"\x00" * FRAME_BYTES).decode(),
    })
    status, sealed = post(f"/v1/voice-turns/{turn}/seal",
                          {"operation_id": f"op_degseal_{op}", "last_sequence": 1})
    transcript = sealed.get("transcript") or {}
    ok = sealed.get("state") == "failed" and transcript.get("state") == "failed"
    print("DEGRADED_OK", ok)
    print("DEGRADED_STATE", sealed.get("state"), transcript.get("reason"))
    print("DEGRADED_TEXT", repr(transcript.get("text")))
    if transcript.get("text"):
        print("FAIL 降级时不得返回文字")
        return 1
    return 0 if ok else 1


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--audio")
    parser.add_argument("--session", required=True)
    parser.add_argument("--ground-truth")
    parser.add_argument("--degraded", action="store_true")
    parser.add_argument("--max-cer", type=float, default=0.05)
    args = parser.parse_args()

    if args.degraded:
        return run_degraded(args.session)
    if not args.audio:
        print("缺少 --audio")
        return 2
    if not engine_ready():
        print("FAIL 引擎未就绪（先运行 pwsh asr/start.ps1）")
        return 2

    with wave.open(args.audio) as f:
        if f.getframerate() != 16000 or f.getnchannels() != 1:
            print("FAIL 需要 16k 单声道 wav")
            return 2
        raw = f.readframes(f.getnframes())[:16000 * 2 * 30]  # 回合上限 30 秒

    partials: list[str] = []
    stop = threading.Event()

    def subscribe(turn_id: str) -> None:
        req = urllib.request.Request(f"{VOICE}/v1/voice-turns/{turn_id}/events")
        try:
            with urllib.request.urlopen(req, timeout=90) as resp:
                for line in resp:
                    if stop.is_set():
                        return
                    text = line.decode().strip()
                    if text.startswith("data:") and "partial" in text:
                        partials.append(text)
        except Exception:
            return

    op = int(time.time())
    status, body = post("/v1/voice-turns", {"operation_id": f"op_e2e_{op}", "session_id": args.session})
    if status != 201:
        print("FAIL create", status, body)
        return 1
    turn = body["turn_id"]
    print("TURN", turn, "vocabulary_version", body.get("vocabulary_version"), "asr_mode", body.get("asr_mode"))

    post(f"/v1/voice-turns/{turn}/start", {"operation_id": f"op_start_{op}"})
    threading.Thread(target=subscribe, args=(turn,), daemon=True).start()
    time.sleep(0.3)

    first_partial_at = None
    seq = 0
    started = time.time()
    for offset in range(0, len(raw), FRAME_BYTES):
        chunk = raw[offset:offset + FRAME_BYTES]
        if not chunk:
            break
        seq += 1
        status, res = post(f"/v1/voice-turns/{turn}/frames", {
            "segment_id": f"seg_{seq:04d}", "sequence": seq,
            "audio_offset_ms": (seq - 1) * FRAME_MS, "duration_ms": FRAME_MS,
            "format_version": "v1", "capture_state": "speech_active",
            "audio_b64": base64.b64encode(chunk).decode(),
        })
        if status != 200:
            print("FAIL frame", seq, status, res)
            return 1
        if res.get("partial_text") and first_partial_at is None:
            first_partial_at = (offset / 2) / 16000

    seal_started = time.time()
    status, sealed = post(f"/v1/voice-turns/{turn}/seal",
                          {"operation_id": f"op_seal_{op}", "last_sequence": seq})
    seal_ms = int((time.time() - seal_started) * 1000)
    stop.set()

    transcript = sealed.get("transcript") or {}
    text = transcript.get("text") or ""
    print("FIRST_PARTIAL_SEC", None if first_partial_at is None else round(first_partial_at, 2))
    print("PARTIAL_EVENTS", len(partials))
    print("SEAL_MS", seal_ms)
    print("FINAL_TEXT", text)

    failures = 0
    if not text:
        print("FAIL 终稿为空")
        failures += 1

    if args.ground_truth:
        with open(args.ground_truth, encoding="utf-8") as fh:
            ground = fh.read().strip()
        score = cer(ground, text)
        print("CER", round(score, 3))
        if score > args.max_cer:
            print(f"FAIL CER {score:.3f} 超过上限 {args.max_cer}")
            failures += 1

    # 采用链路：review 才能采用，重复采用幂等
    status, adopted = post(f"/v1/voice-turns/{turn}/adopt", {"operation_id": f"op_adopt_{op}"})
    print("ADOPT_STATUS", status, "adopted_at" in adopted)
    if status != 200 or "adopted_at" not in adopted:
        print("FAIL 采用失败")
        failures += 1

    # 取消后不得再采用
    op2 = op + 1
    status, body2 = post("/v1/voice-turns", {"operation_id": f"op_c_{op2}", "session_id": args.session})
    turn2 = body2.get("turn_id")
    post(f"/v1/voice-turns/{turn2}/cancel", {"operation_id": f"op_cancel_{op2}"})
    status, res2 = post(f"/v1/voice-turns/{turn2}/adopt", {"operation_id": f"op_adopt2_{op2}"})
    print("ADOPT_AFTER_CANCEL", status, res2.get("code"))
    if status != 409 or res2.get("code") != "VOICE_TURN_CANCELLED":
        print("FAIL 取消后仍可采用")
        failures += 1

    print("ELAPSED_SEC", round(time.time() - started, 1))
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
