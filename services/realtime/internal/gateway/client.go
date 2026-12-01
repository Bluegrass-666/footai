// gateway 只读客户端：会话状态与快照基线。
package gateway

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// Client 是 gateway 的只读客户端。
type Client struct {
	base string
	hc   *http.Client
}

// New 创建客户端；base 形如 http://127.0.0.1:8080。
func New(base string) *Client {
	return &Client{
		base: strings.TrimRight(base, "/"),
		hc:   &http.Client{Timeout: 800 * time.Millisecond},
	}
}

// Session 是 watcher 需要的会话字段。
type Session struct {
	State          string `json:"state"`
	ControlVersion int    `json:"control_version"`
}

// Session 读取会话状态与控制版本；不存在返回错误。
func (c *Client) Session(ctx context.Context, sessionID string) (*Session, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		fmt.Sprintf("%s/v1/watch-sessions/%s", c.base, url.PathEscape(sessionID)), nil)
	if err != nil {
		return nil, err
	}
	httpx.PropagateRequestID(ctx, req)
	req.Header.Set("X-Watch-Session", sessionID)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("gateway session status %d", resp.StatusCode)
	}
	var body Session
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64<<10)).Decode(&body); err != nil {
		return nil, err
	}
	return &body, nil
}

// Snapshot 读取会话快照原文；只接受 200。
func (c *Client) Snapshot(ctx context.Context, sessionID string) (json.RawMessage, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		fmt.Sprintf("%s/v1/watch-sessions/%s/snapshot", c.base, url.PathEscape(sessionID)), nil)
	if err != nil {
		return nil, err
	}
	httpx.PropagateRequestID(ctx, req)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("gateway snapshot status %d", resp.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return nil, err
	}
	if !json.Valid(raw) {
		return nil, fmt.Errorf("gateway snapshot is not json")
	}
	return json.RawMessage(raw), nil
}
