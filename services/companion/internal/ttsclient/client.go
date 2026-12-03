// Package ttsclient 访问合成服务。
//
// 约束（CP3 施工设计 §4、§5）：合成属可放弃能力，任何失败都只让本回合没有声音，
// 不影响已呈现的文字；超时要短，失败要能区分超时与业务拒绝。
package ttsclient

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// 访问层错误。
var (
	// ErrNotEligible 表示回合不合格（409 speech_not_eligible）。
	ErrNotEligible = errors.New("speech not eligible")
	// ErrTooLong 表示超长（409 speech_too_long）。
	ErrTooLong = errors.New("speech too long")
	// ErrTimeout 表示合成超时（504）。
	ErrTimeout = errors.New("speech timeout")
	// ErrFailed 表示合成失败或队列满（502）。
	ErrFailed = errors.New("speech failed")
	// ErrVoiceInUse 表示另一位会话正占用声音（409 voice_in_use）。
	ErrVoiceInUse = errors.New("voice in use")
	// ErrUnavailable 表示合成服务不可达。
	ErrUnavailable = errors.New("tts unavailable")
)

// Request 是一次合成请求。
type Request struct {
	SpeechID            string `json:"speech_id"`
	TurnID              string `json:"turn_id"`
	SessionID           string `json:"session_id"`
	ControlVersion      int    `json:"control_version"`
	FactSnapshotVersion string `json:"fact_snapshot_version,omitempty"`
	VoicePolicy         string `json:"voice_policy"`
	Text                string `json:"text"`
	MaxDurationMs       int    `json:"max_duration_ms"`
	SegmentIndex        int    `json:"segment_index"`
	SegmentCount        int    `json:"segment_count"`
	Lang                string `json:"lang,omitempty"`
}

// Result 是合成结果。
type Result struct {
	SpeechID     string `json:"speech_id"`
	Mode         string `json:"mode"`
	DurationMs   int    `json:"duration_ms"`
	SegmentIndex int    `json:"segment_index"`
	SegmentCount int    `json:"segment_count"`
	ExpiresAt    string `json:"expires_at"`
}

// Client 是合成服务的 HTTP 客户端。
type Client struct {
	base string
	hc   *http.Client
}

// New 创建客户端。base 形如 http://127.0.0.1:8087。
func New(base string) *Client {
	return &Client{
		base: strings.TrimRight(base, "/"),
		hc:   &http.Client{Timeout: 12 * time.Second},
	}
}

// Synthesize 请求合成。超时以 ErrTimeout 返回，其余映射到具体错误。
func (c *Client) Synthesize(ctx context.Context, req Request) (*Result, error) {
	body, err := json.Marshal(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/v1/speech", bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, httpReq)
	httpReq.Header.Set("Content-Type", "application/json")

	resp, err := c.hc.Do(httpReq)
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, ErrTimeout
		}
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()

	switch resp.StatusCode {
	case http.StatusAccepted:
		var out Result
		if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
			return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
		}
		return &out, nil
	case http.StatusBadGateway:
		return nil, ErrFailed
	case http.StatusGatewayTimeout:
		return nil, ErrTimeout
	case http.StatusConflict:
		var e struct {
			Code string `json:"code"`
		}
		_ = json.NewDecoder(resp.Body).Decode(&e)
		if e.Code == "speech_too_long" {
			return nil, ErrTooLong
		}
		if e.Code == "voice_in_use" {
			return nil, ErrVoiceInUse
		}
		return nil, ErrNotEligible
	default:
		return nil, fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
}
