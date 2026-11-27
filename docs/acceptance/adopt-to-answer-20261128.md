# 语音采用 → 文字提问：端到端取证

- 时间：2026-11-28 03:16:12
- 会话：eb6bdad32c6aa7be8ee95dba3459df99
- 语音回合：vt_a6ff0f9b4a8f71322b78157f
- 陪看回合：ct-2166270787363175

> 原始响应，未加工。对照 docs/acceptance/adopt-to-answer-runbook.md 的人工清单逐项确认。

## 建立本场会话

- HTTP 201
- 响应：`{"session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "match_id": "demo-001", "subject_kind": "guest", "state": "active", "mode": "quiet", "quiet": true, "text_only": true, "low_motion": false, "spoiler_mode": "strict", "control_version": 1, "started_at": "2026-11-28T03:16:12.372104+08:00", "ended_at": null, "ended_reason": null, "expires_at": "2026-11-28T09:16:12.372104+08:00", "last_seen_at": "2026-11-28T03:16:12.372104+08:00", "display_mode": "personal", "visibility_profile": "private", "retained_until": "2026-11-28T03:46:12.372104+08:00"}`

## ① 创建语音回合

- HTTP 201
- 响应：`{"asr_mode": "final_fixed", "asr_stub": true, "audio_contract": {"format_version": "v1", "channels": 1, "sample_rate_hz": 16000, "encoding": "pcm_s16le", "frame_ms": 20, "max_turn_seconds": 30, "max_silence_ms": 1800, "max_inflight_frames": 2000, "capture_permission": "user_initiated"}, "capture_state": "requesting", "contract_version": "1.5.0", "expires_at": "2026-11-28T03:21:12.407775+08:00", "max_turn_seconds": 30, "plain_user_notice": "只在你主动开始的这一段内接收声音；随时可以停止。", "session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "state": "created", "turn_id": "vt_a6ff0f9b4a8f71322b78157f", "vocabulary_terms`

## ② 用户点开始

- HTTP 200
- 响应：`{"capture_state": "capturing", "created_at": "2026-11-28T03:16:12.407775+08:00", "expires_at": "2026-11-28T03:21:12.407775+08:00", "last_sequence": 0, "session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "state": "active", "turn_id": "vt_a6ff0f9b4a8f71322b78157f"}`

## ③ 上传一段音频

- HTTP 200
- 响应：`{"last_sequence": 1, "partial_text": "", "received": true, "segment_id": "seg_0001", "sequence": 1, "turn_id": "vt_a6ff0f9b4a8f71322b78157f", "turn_state": "active"}`

## ④ 封口得到文字

- HTTP 200
- 响应：`{"capture_state": "review", "created_at": "2026-11-28T03:16:12.407775+08:00", "expires_at": "2026-11-28T03:21:12.407775+08:00", "last_sequence": 1, "sealed_at": "2026-11-28T03:16:12.434065+08:00", "session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "state": "review", "transcript": {"reason": "", "state": "review", "stub": true, "text": "刚才那个判罚是怎么回事"}, "turn_id": "vt_a6ff0f9b4a8f71322b78157f"}`

## ⑤ 用户点采用

- HTTP 200
- 响应：`{"adopted_at": "2026-11-28T03:16:12.447862+08:00", "capture_state": "review", "created_at": "2026-11-28T03:16:12.407775+08:00", "expires_at": "2026-11-28T03:21:12.407775+08:00", "last_sequence": 1, "sealed_at": "2026-11-28T03:16:12.434065+08:00", "session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "state": "review", "turn_id": "vt_a6ff0f9b4a8f71322b78157f", "user_notice": "这段文字已记下。点发送后我会按本场可见的信息回答；不点发送就不会提交。"}`

## ⑥ 点发送（带编辑后文字与来源回合）

- HTTP 201
- 响应：`{"turn_id": "ct-2166270787363175", "session_id": "eb6bdad32c6aa7be8ee95dba3459df99", "origin": "user_voice", "state": "received", "input_disposition": "accepted", "presentation_policy": "text_only", "control_version": 1, "fact_snapshot_version": null, "source_voice_turn_id": "vt_a6ff0f9b4a8f71322b78157f", "reply_class": null, "reply_chars": null, "blocked_reason": null, "opened_at": "2026-11-28T03:16:12.479529+08:00", "presented_at": null}`

- 采用后的用户提示：**这段文字已记下。点发送后我会按本场可见的信息回答；不点发送就不会提交。**

## 回答

- 事件 `reply.planned`：`{"control_version": 1, "fact_snapshot_version": "fact-v1", "kind": "fact_pending", "max_sentences": 2, "turn_id": "ct-2166270787363175"}`
- 回答（fact_pending）：这条信息还在核对，我先不把它当作结论。

- 终态：`presented`，类别 `fact_pending`
- 库里记录（origin|来源语音回合）：`user_voice|vt_a6ff0f9b4a8f71322b78157f`
- 用户实际提交的文字：`刚才那个判罚是怎么回事，这次判罚对吗`（识别原文：`刚才那个判罚是怎么回事`）

