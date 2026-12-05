package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
)

// 终场结语预热。
//
// 合同（openspec: replay-commentary，add-closing-prewarm）：
//   - 回放进行到本场总分钟 − 5 时预热一次；
//   - 文案由 director 生成并在终场复用，保证与预热语音是同一段文字；
//   - 失败只记日志，不重试、不阻塞事件。

const prewarmWindowMinutes = 5.0

type replayStatus struct {
	Running         bool    `json:"running"`
	ReplayID        string  `json:"replay_id"`
	ElapsedMinutes  float64 `json:"elapsed_minutes"`
	DurationMinutes int     `json:"duration_minutes"`
	Speed           float64 `json:"speed"`
}

// fetchReplayStatus 读取 facts 的回放只读状态；失败返回错误，由调用方静默处理。
func fetchReplayStatus(ctx context.Context, matchID string) (*replayStatus, error) {
	ctx, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	base := strings.TrimSuffix(baseURL("FACTS_BASE_URL", "http://127.0.0.1:8081"), "/")
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		base+"/v1/admin/replays/"+matchID, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("X-Admin-Token", strings.TrimSpace(envOr("REPLAY_ADMIN_TOKEN", "")))
	resp, err := (&http.Client{Timeout: 1200 * time.Millisecond}).Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return nil, io.ErrUnexpectedEOF
	}
	var st replayStatus
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<10)).Decode(&st); err != nil {
		return nil, err
	}
	return &st, nil
}

// warmSpeech 让 tts 先合成并缓存一段文字；失败只返回错误。
func warmSpeech(ctx context.Context, text string) error {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	base := strings.TrimSuffix(baseURL("TTS_BASE_URL", "http://127.0.0.1:8087"), "/")
	body, _ := json.Marshal(map[string]string{"text": text, "lang": "zh"})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/v1/speech/warm", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := (&http.Client{Timeout: 25 * time.Second}).Do(req)
	if err != nil {
		return err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusAccepted {
		return io.ErrUnexpectedEOF
	}
	return nil
}

// shouldPrewarm 判断是否进入预热窗口。
func shouldPrewarm(st *replayStatus) bool {
	if st == nil || !st.Running || st.DurationMinutes <= 0 {
		return false
	}
	return st.ElapsedMinutes >= float64(st.DurationMinutes)-prewarmWindowMinutes
}
