// Package gatewayclient 只读访问 gateway 的本场会话。
//
// 约束（施工设计 §5.3）：跨服务只走 HTTP，不读别人的表；
// 超时要短，失败必须返回明确错误，让上层降级而不是拿空值继续。
package gatewayclient

import (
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
	// ErrSessionNotFound 表示会话不存在（404）。
	ErrSessionNotFound = errors.New("session not found")
	// ErrUnavailable 表示 gateway 不可用或返回了无法解析的响应。
	ErrUnavailable = errors.New("gateway unavailable")
)

// Session 是判断"现在还能不能回应"所需的最小字段集。
type Session struct {
	SessionID      string `json:"session_id"`
	MatchID        string `json:"match_id"`
	State          string `json:"state"`
	Quiet          bool   `json:"quiet"`
	TextOnly       bool   `json:"text_only"`
	SpoilerMode    string `json:"spoiler_mode"`
	ControlVersion int    `json:"control_version"`
	// SupportedSide 是本场「我的主队」：home/away；未选为 nil。
	SupportedSide *string `json:"supported_side"`
}

// Client 是 gateway 的只读客户端。
type Client struct {
	base   string
	hc     *http.Client
	maxLen int64
}

// New 创建客户端。base 形如 http://127.0.0.1:8080。
func New(base string) *Client {
	return &Client{
		base:   strings.TrimRight(base, "/"),
		hc:     &http.Client{Timeout: 800 * time.Millisecond},
		maxLen: 1 << 20,
	}
}

// GetSession 读取本场会话。失败时返回包装后的明确错误。
func (c *Client) GetSession(ctx context.Context, sessionID string) (*Session, error) {
	url := fmt.Sprintf("%s/v1/watch-sessions/%s", c.base, sessionID)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, req)
	req.Header.Set("X-Watch-Session", sessionID)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()

	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusNotFound:
		return nil, ErrSessionNotFound
	default:
		return nil, fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}

	var s Session
	dec := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, c.maxLen))
	if err := dec.Decode(&s); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	if s.ControlVersion <= 0 {
		return nil, fmt.Errorf("%w: control_version 缺失", ErrUnavailable)
	}
	return &s, nil
}

// SetQuiet 把本场切换为安静。控制版本冲突时返回 ErrUnavailable，
// 由上层决定是否如实告诉用户"这次没切换成功"。
func (c *Client) SetQuiet(ctx context.Context, sessionID string, expectedVersion int) error {
	return c.patch(ctx, sessionID, map[string]any{"quiet": true, "expected_version": expectedVersion})
}

// EndSession 结束本场。已结束视为成功（幂等）。
func (c *Client) EndSession(ctx context.Context, sessionID string) error {
	url := fmt.Sprintf("%s/v1/watch-sessions/%s/end", c.base, sessionID)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, http.NoBody)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, req)
	req.Header.Set("X-Watch-Session", sessionID)
	resp, err := c.hc.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode == http.StatusOK || resp.StatusCode == http.StatusConflict {
		return nil
	}
	return fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
}

func (c *Client) patch(ctx context.Context, sessionID string, body map[string]any) error {
	payload, err := json.Marshal(body)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	url := fmt.Sprintf("%s/v1/watch-sessions/%s/controls", c.base, sessionID)
	req, err := http.NewRequestWithContext(ctx, http.MethodPatch, url, strings.NewReader(string(payload)))
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, req)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Watch-Session", sessionID)
	resp, err := c.hc.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	return nil
}
