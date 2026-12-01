// Package session 只读访问 gateway 的本场会话。
//
// 合成服务需要三类判断：会话是否仍活动、是否处于共享显示、控制版本是否还是请求时那一个。
// 跨服务只走 HTTP，不读别人的表；超时短，失败明确报错，由上层拒绝合成或读取。
package session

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
	// ErrNotFound 表示会话不存在（404）。
	ErrNotFound = errors.New("session not found")
	// ErrUnavailable 表示 gateway 不可用或返回了无法解析的响应。
	ErrUnavailable = errors.New("gateway unavailable")
)

// Session 是判断"这段音频还能不能给"所需的最小字段集。
type Session struct {
	SessionID      string `json:"session_id"`
	State          string `json:"state"`
	DisplayMode    string `json:"display_mode"`
	TextOnly       bool   `json:"text_only"`
	ControlVersion int    `json:"control_version"`
}

// Provider 读取会话；测试可用假实现替换。
type Provider interface {
	GetSession(ctx context.Context, sessionID string) (*Session, error)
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

// GetSession 读取本场会话。
func (c *Client) GetSession(ctx context.Context, sessionID string) (*Session, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		fmt.Sprintf("%s/v1/watch-sessions/%s", c.base, sessionID), nil)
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
		return nil, ErrNotFound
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
