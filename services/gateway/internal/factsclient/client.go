// Package factsclient 只读访问 facts 的公开快照。
//
// 用途：会话级快照需要事实状态与比分，而事实的拥有者是 facts。
// 只在读取路径使用，失败必须降级为 unavailable，不得返回上一次的值。
package factsclient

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
	// ErrMatchNotFound 表示场次不存在。
	ErrMatchNotFound = errors.New("match not found")
	// ErrUnavailable 表示 facts 不可用或响应无法解析。
	ErrUnavailable = errors.New("facts unavailable")
)

// SafetyState 是三项暂停开关的并集结果。
type SafetyState struct {
	Voice         bool  `json:"voice"`
	Action        bool  `json:"action"`
	Proactive     bool  `json:"proactive"`
	SafetyVersion int64 `json:"safety_version"`
}

// Snapshot 是 facts 的公开最小状态。
type Snapshot struct {
	MatchID        string       `json:"match_id"`
	Version        int          `json:"version"`
	State          string       `json:"state"`
	LedgerPosition int64        `json:"ledger_position"`
	Completeness   string       `json:"completeness"`
	ScoreHome      *int         `json:"score_home"`
	ScoreAway      *int         `json:"score_away"`
	Safety         *SafetyState `json:"safety,omitempty"`
}

// Client 是 facts 的只读客户端。
type Client struct {
	base string
	hc   *http.Client
}

// New 创建客户端。base 形如 http://127.0.0.1:8081。
func New(base string) *Client {
	return &Client{base: strings.TrimRight(base, "/"), hc: &http.Client{Timeout: 800 * time.Millisecond}}
}

// Get 读取某场次的公开快照。
func (c *Client) Get(ctx context.Context, matchID string) (*Snapshot, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		fmt.Sprintf("%s/v1/matches/%s/snapshot", c.base, matchID), nil)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, req)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusNotFound:
		return nil, ErrMatchNotFound
	default:
		return nil, fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	var sn Snapshot
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20)).Decode(&sn); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	return &sn, nil
}
