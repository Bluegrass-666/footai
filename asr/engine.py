"""本地语音识别引擎。

对外只提供本机 HTTP 接口；音频只在本进程内存里存在，不落盘、不出网。

  GET  /health                  就绪、模型标识与版本
  POST /session                 开一个识别会话，返回 session_id
  POST /session/{id}/chunk      送一块音频（base64 pcm_s16le 16k 单声道），返回增量文字
  POST /session/{id}/final      封口，用大模型 + 热词出终稿，随后销毁会话
  DELETE /session/{id}          取消并销毁会话（不产生终稿）

设计约束（见 openspec/changes/add-voice-transcription/design.md）：
  · 两个模型在启动时加载并预热，识别请求不触发加载
  · 流式小模型只负责"边说边出"，终稿一律由大模型生成
  · 封口前裁掉尾部无语音块，避免模型在静音上自编内容
  · 热词只喂给大模型，走解码期，不做文字层替换
"""
from __future__ import annotations

import base64
import json
import os
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

import numpy as np

ENGINE_VERSION = "0.1.0"
STREAM_MODEL = "paraformer-zh-streaming"
FINAL_MODEL = "paraformer-zh"

CHUNK_SIZE = [0, 10, 5]          # 600 毫秒一块
CHUNK_STRIDE = CHUNK_SIZE[1] * 960
SAMPLE_RATE = 16000
TAIL_RMS_FLOOR = 0.01            # 尾部静音判定阈值
MAX_SESSION_SECONDS = 60         # 单会话音频上限，超出只保留最近部分
MAX_SESSIONS = 8
MAX_RSS_MB = 4096                # 常驻内存上限，超过则拒绝开新会话

_lock = threading.Lock()
_sessions: dict[str, dict] = {}
_state = {"ready": False, "stream": None, "final": None, "load_error": None}


def _load_models() -> None:
    from funasr import AutoModel

    started = time.time()
    _state["stream"] = AutoModel(model=STREAM_MODEL, device="cpu", disable_update=True)
    _state["final"] = AutoModel(model=FINAL_MODEL, device="cpu", disable_update=True)
    # 预热：跑一小段静音，确认推理链路可用
    warm = np.zeros(SAMPLE_RATE // 2, dtype=np.float32)
    with _lock:
        _state["stream"].generate(
            input=warm, cache={}, is_final=True, chunk_size=CHUNK_SIZE,
            encoder_chunk_look_back=4, decoder_chunk_look_back=1,
        )
    _state["ready"] = True
    print(f"[engine] 模型就绪，用时 {time.time() - started:.1f}s", flush=True)


def _load_models_async() -> None:
    try:
        _load_models()
    except Exception as exc:  # 启动失败要留下可操作的信息，不能静默
        _state["load_error"] = f"{type(exc).__name__}: {exc}"
        traceback.print_exc()
        print("[engine] 模型加载失败，引擎不可用", flush=True)


def _rss_mb() -> float | None:
    """当前进程常驻内存（MB）。取不到返回 None，不影响主流程。"""
    try:
        import psutil

        return round(psutil.Process().memory_info().rss / (1024 * 1024), 1)
    except Exception:
        return None


def _tail_trim(audio: np.ndarray) -> np.ndarray:
    """裁掉结尾无语音的块；保留至少一块。"""
    end = len(audio)
    while end > CHUNK_STRIDE:
        block = audio[max(0, end - CHUNK_STRIDE):end]
        if float(np.sqrt(np.mean(block ** 2))) >= TAIL_RMS_FLOOR:
            break
        end -= CHUNK_STRIDE
    return audio[:end]


def _decoder_kwargs() -> dict:
    return dict(chunk_size=CHUNK_SIZE, encoder_chunk_look_back=4, decoder_chunk_look_back=1)


class Handler(BaseHTTPRequestHandler):
    server_version = "football-asr/" + ENGINE_VERSION

    def log_message(self, fmt: str, *args) -> None:  # 只记错误，成功不刷屏
        if not str(args[1] if len(args) > 1 else "").startswith("2"):
            sys.stderr.write("[engine] " + (fmt % args) + "\n")

    # ---- 工具 ----
    def _json(self, code: int, payload: dict) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict:
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0:
            return {}
        return json.loads(self.rfile.read(length).decode("utf-8"))

    # ---- 路由 ----
    def do_GET(self) -> None:
        path = urlparse(self.path).path
        if path == "/health":
            missing = []
            if _state["stream"] is None:
                missing.append(STREAM_MODEL)
            if _state["final"] is None:
                missing.append(FINAL_MODEL)
            ok = _state["ready"] and not missing
            self._json(200 if ok else 503, {
                "status": "ready" if ok else ("loading" if not _state["load_error"] else "failed"),
                "engine_version": ENGINE_VERSION,
                "models": {
                    "stream": STREAM_MODEL,
                    "final": FINAL_MODEL,
                    "cache": os.environ.get("MODELSCOPE_CACHE", "(default)"),
                },
                "sessions": len(_sessions),
                "memory_mb": _rss_mb(),
                "memory_limit_mb": MAX_RSS_MB,
                "error": _state["load_error"],
            })
            return
        self._json(404, {"error": "not_found"})

    def do_POST(self) -> None:
        path = urlparse(self.path).path
        try:
            if path == "/session":
                self._handle_session()
            elif path.endswith("/chunk") and path.startswith("/session/"):
                self._handle_chunk(path.split("/")[2])
            elif path.endswith("/final") and path.startswith("/session/"):
                self._handle_final(path.split("/")[2])
            else:
                self._json(404, {"error": "not_found"})
        except Exception as exc:
            traceback.print_exc()
            self._json(500, {"error": type(exc).__name__, "detail": str(exc)[:200]})

    def do_DELETE(self) -> None:
        path = urlparse(self.path).path
        if path.startswith("/session/"):
            sid = path.split("/")[2]
            _sessions.pop(sid, None)
            self._json(200, {"deleted": sid})
            return
        self._json(404, {"error": "not_found"})

    # ---- 业务 ----
    def _handle_session(self) -> None:
        if not _state["ready"]:
            self._json(503, {"error": "engine_not_ready", "detail": _state["load_error"]})
            return
        if len(_sessions) >= MAX_SESSIONS:
            self._json(429, {"error": "too_many_sessions", "limit": MAX_SESSIONS})
            return
        rss = _rss_mb()
        if rss is not None and rss > MAX_RSS_MB:
            self._json(429, {"error": "memory_limit", "limit_mb": MAX_RSS_MB, "memory_mb": rss})
            return
        sid = f"s{int(time.time() * 1000)}-{len(_sessions)}"
        _sessions[sid] = {"cache": {}, "text": "", "audio": np.zeros(0, dtype=np.float32), "created": time.time()}
        self._json(201, {"session_id": sid, "stream_model": STREAM_MODEL, "final_model": FINAL_MODEL})

    def _handle_chunk(self, sid: str) -> None:
        session = _sessions.get(sid)
        if session is None:
            self._json(404, {"error": "session_not_found"})
            return
        body = self._read_json()
        raw = base64.b64decode(body.get("audio_b64", ""))
        audio = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
        if audio.size == 0:
            self._json(400, {"error": "empty_chunk"})
            return

        is_final = bool(body.get("is_final", False))
        with _lock:
            res = _state["stream"].generate(
                input=audio, cache=session["cache"], is_final=is_final, **_decoder_kwargs()
            )
        delta = res[0]["text"] if res else ""
        session["text"] += delta
        session["audio"] = np.concatenate([session["audio"], audio])
        if len(session["audio"]) > MAX_SESSION_SECONDS * SAMPLE_RATE:
            session["audio"] = session["audio"][-MAX_SESSION_SECONDS * SAMPLE_RATE:]
        self._json(200, {"delta": delta, "text": session["text"]})

    def _handle_final(self, sid: str) -> None:
        session = _sessions.pop(sid, None)
        if session is None:
            self._json(404, {"error": "session_not_found"})
            return
        body = self._read_json()
        hotwords = body.get("hotwords") or []
        audio = _tail_trim(session["audio"])
        started = time.time()
        kwargs = dict(language="zh", use_itn=True)
        hot = " ".join(w for w in hotwords if w) if hotwords else ""
        if hot:
            kwargs["hotword"] = hot
        with _lock:
            res = _state["final"].generate(input=audio, **kwargs)
        text = res[0]["text"] if res else ""
        self._json(200, {
            "text": "".join(text.split()) if " " in text else text,
            "partial_text": session["text"],
            "hotword_count": len(hotwords),
            "audio_seconds": round(len(audio) / SAMPLE_RATE, 2),
            "elapsed_ms": int((time.time() - started) * 1000),
        })


def main() -> None:
    port = int(os.environ.get("ASR_ENGINE_PORT", "8090"))
    threading.Thread(target=_load_models_async, daemon=True).start()
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"[engine] listening on 127.0.0.1:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
