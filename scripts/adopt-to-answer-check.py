#!/usr/bin/env python3
"""端到端取证：语音采用 → 文字提问 → 回合回答。

只做证据收集：把每一步的真实响应写进 markdown，由人对照 runbook 验收。
需要 gateway(8080/18080)、facts(8081/18081)、companion(8082/18082)、voice(8086/18086)
已经在跑，且 .env.local 里配置了数据库。

用法：
    python scripts/adopt-to-answer-check.py --out docs/acceptance/adopt-to-answer-<日期>.md
"""
import argparse
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

TERMINAL = {"presented", "rejected", "degraded", "cancelled"}


def call(method, url, body=None, headers=None, timeout=20):
    data = None
    hdrs = {"Content-Type": "application/json"}
    if headers:
        hdrs.update(headers)
    if body is not None:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(url, data=data, method=method, headers=hdrs)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw = r.read().decode("utf-8")
            return r.status, (json.loads(raw) if raw.strip() else {})
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        try:
            return e.code, json.loads(raw)
        except json.JSONDecodeError:
            return e.code, {"raw": raw}


def sse(companion, turn_id, deadline=25):
    events = []
    try:
        with urllib.request.urlopen(urllib.request.Request(f"{companion}/v1/companion-turns/{turn_id}/events"),
                                    timeout=deadline) as r:
            name = None
            for raw in r:
                line = raw.decode("utf-8").rstrip("\n")
                if line.startswith("event:"):
                    name = line[6:].strip()
                elif line.startswith("data:"):
                    try:
                        data = json.loads(line[5:].strip())
                    except json.JSONDecodeError:
                        continue
                    events.append({"event": name, "data": data})
                    if name in ("reply.ready", "reply.cancelled"):
                        return events
    except Exception as e:
        events.append({"event": "error", "data": {"error": str(e)}})
    return events


def psql(sql):
    env = {}
    with open(".env.local", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                env[k.strip()] = v.strip()
    out = subprocess.run(
        ["docker", "compose", "--env-file", ".env.local", "-f",
         "infrastructure/compose/compose.yaml", "exec", "-T", "postgres",
         "psql", "-U", env.get("POSTGRES_USER", "postgres"), "-d", env.get("POSTGRES_DB", "postgres"),
         "-v", "ON_ERROR_STOP=1", "-tAc", sql],
        capture_output=True, text=True, check=False)
    return (out.stdout or out.stderr).strip()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gateway", default="http://127.0.0.1:18080")
    ap.add_argument("--voice", default="http://127.0.0.1:18086")
    ap.add_argument("--companion", default="http://127.0.0.1:18082")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    steps = []

    status, sess = call("POST", args.gateway + "/v1/watch-sessions", {"match_id": "demo-001"})
    if status // 100 != 2:
        print(f"建会话失败: {status} {sess}", file=sys.stderr)
        return 2
    sid = sess["session_id"]
    steps.append(("建立本场会话", status, sess))

    op = lambda: str(uuid.uuid4())  # noqa: E731
    status, vt = call("POST", args.voice + "/v1/voice-turns", {"session_id": sid, "operation_id": op()})
    turn = vt.get("turn_id")
    steps.append(("① 创建语音回合", status, vt))

    status, started = call("POST", f"{args.voice}/v1/voice-turns/{turn}/start", {"operation_id": op()})
    steps.append(("② 用户点开始", status, started))

    frame = {"segment_id": "seg_0001", "sequence": 1, "audio_offset_ms": 0, "duration_ms": 20,
             "format_version": "v1", "capture_state": "speech_active"}
    status, framed = call("POST", f"{args.voice}/v1/voice-turns/{turn}/frames", frame)
    steps.append(("③ 上传一段音频", status, framed))

    status, sealed = call("POST", f"{args.voice}/v1/voice-turns/{turn}/seal",
                          {"operation_id": op(), "last_sequence": 1})
    transcript = (sealed.get("transcript") or {}).get("text", "")
    steps.append(("④ 封口得到文字", status, sealed))

    status, adopted = call("POST", f"{args.voice}/v1/voice-turns/{turn}/adopt", {"operation_id": op()})
    steps.append(("⑤ 用户点采用", status, adopted))

    # 模拟客户端的编辑：在识别文字后加一句，证明提交的是用户版本而不是识别原文
    edited = (transcript or "刚才那个判罚是怎么回事") + "，这次判罚对吗"
    status, turnres = call("POST", args.companion + "/v1/companion-turns",
                           {"session_id": sid, "origin": "user_voice", "text": edited,
                            "source_voice_turn_id": turn},
                           {"Idempotency-Key": op()})
    steps.append(("⑥ 点发送（带编辑后文字与来源回合）", status, turnres))

    ctid = turnres.get("turn_id")
    events = sse(args.companion, ctid) if ctid else []
    state = call("GET", f"{args.companion}/v1/companion-turns/{ctid}")[1] if ctid else {}

    row = psql(f"select origin || '|' || coalesce(source_voice_turn_id,'') from app.companion_turns "
               f"where turn_id = '{ctid}'") if ctid else ""

    lines = ["# 语音采用 → 文字提问：端到端取证", "",
             f"- 时间：{time.strftime('%Y-%m-%d %H:%M:%S')}",
             f"- 会话：{sid}", f"- 语音回合：{turn}", f"- 陪看回合：{ctid}", "",
             "> 原始响应，未加工。对照 docs/acceptance/adopt-to-answer-runbook.md 的人工清单逐项确认。", ""]
    for name, st, payload in steps:
        lines.append(f"## {name}")
        lines.append("")
        lines.append(f"- HTTP {st}")
        lines.append(f"- 响应：`{json.dumps(payload, ensure_ascii=False)[:600]}`")
        lines.append("")
    if adopted.get("user_notice"):
        lines.append(f"- 采用后的用户提示：**{adopted['user_notice']}**")
        lines.append("")
    lines.append("## 回答")
    lines.append("")
    for ev in events:
        data = ev["data"]
        if ev["event"] == "reply.ready" and data.get("text"):
            lines.append(f"- 回答（{data.get('class')}）：{data['text']}")
        else:
            lines.append(f"- 事件 `{ev['event']}`：`{json.dumps(data, ensure_ascii=False)[:300]}`")
    lines.append("")
    lines.append(f"- 终态：`{state.get('state')}`，类别 `{state.get('reply_class')}`")
    lines.append(f"- 库里记录（origin|来源语音回合）：`{row}`")
    lines.append(f"- 用户实际提交的文字：`{edited}`（识别原文：`{transcript}`）")
    lines.append("")

    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"已写入 {args.out}")

    call("POST", args.gateway + f"/v1/watch-sessions/{sid}/end", {}, headers={"X-Watch-Session": sid})
    psql(f"delete from app.companion_turns where session_id = '{sid}'")
    return 0


if __name__ == "__main__":
    sys.exit(main())
