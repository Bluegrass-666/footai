// Package factsclient 读取 facts 服务的会话范围快照。
//
// 只读，不实现任何投影规则：哪些槽位能说由 facts 决定，
// companion 拿到什么就说什么（施工设计 §5.2）。
package factsclient

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// 访问层错误。
var (
	// ErrMatchNotFound 表示场次不存在（404）。
	ErrMatchNotFound = errors.New("match not found")
	// ErrUnavailable 表示 facts 不可用或响应无法解析。
	ErrUnavailable = errors.New("facts unavailable")
)

// Slot 是一个已确认槽位。
type Slot struct {
	Slot     string `json:"slot"`
	Position int    `json:"position"`
	Summary  string `json:"summary,omitempty"`
	Minute   *int   `json:"minute,omitempty"`
}

// PendingSlot 是待确认槽位：只给槽位名与原因，不给候选内容。
type PendingSlot struct {
	Slot   string `json:"slot"`
	Reason string `json:"reason"`
}

// Correction 是更正记录。
type Correction struct {
	Slot     string `json:"slot"`
	Position int    `json:"position"`
}

// SafetyState 是三项暂停开关的并集结果。
type SafetyState struct {
	Voice         bool  `json:"voice"`
	Action        bool  `json:"action"`
	Proactive     bool  `json:"proactive"`
	SafetyVersion int64 `json:"safety_version"`
}

// EventDetail 是事件的最小公开详情。
type EventDetail struct {
	Card      string `json:"card,omitempty"`
	Player    string `json:"player,omitempty"`
	PlayerIn  string `json:"player_in,omitempty"`
	PlayerOut string `json:"player_out,omitempty"`
	Decision  string `json:"decision,omitempty"`
}

// RecentEvent 是快照里的有界事件项：只含已确认与更正后事件。
type RecentEvent struct {
	EventKey string       `json:"event_key"`
	Slot     string       `json:"slot"`
	Kind     string       `json:"kind"`
	Status   string       `json:"status"`
	Minute   *int         `json:"minute"`
	Team     *string      `json:"team"`
	Detail   *EventDetail `json:"detail,omitempty"`
	Position int          `json:"position"`
}

// Snapshot 是 companion 可引用的最小事实投影。
type Snapshot struct {
	MatchID         string        `json:"match_id"`
	SnapshotVersion string        `json:"snapshot_version"`
	Visibility      string        `json:"visibility"`
	State           string        `json:"state"`
	LedgerPosition  int           `json:"ledger_position"`
	Score           Score         `json:"score"`
	ConfirmedSlots  []Slot        `json:"confirmed_slots"`
	PendingSlots    []PendingSlot `json:"pending_slots"`
	Corrections     []Correction  `json:"corrections"`
	RecentEvents    []RecentEvent `json:"recent_events"`
	ConfirmedEventCount int       `json:"confirmed_event_count"`
	SlotCoverage    string        `json:"slot_coverage"`
	RenderingRule   string        `json:"rendering_rule"`
	Safety          *SafetyState  `json:"safety,omitempty"`
}

// Safety 读取某场次的暂停开关；读取失败按不可用处理。
func (c *Client) Safety(ctx context.Context, matchID string) (*SafetyState, error) {
	u := fmt.Sprintf("%s/v1/matches/%s/safety", c.base, url.PathEscape(matchID))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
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
	var s SafetyState
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20)).Decode(&s); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	return &s, nil
}

// Score 是当前公开比分。
type Score struct {
	Home *int `json:"home"`
	Away *int `json:"away"`
}

// Client 是 facts 的只读客户端。
type Client struct {
	base string
	hc   *http.Client
}

// New 创建客户端。base 形如 http://127.0.0.1:8081。
func New(base string) *Client {
	return &Client{
		base: strings.TrimRight(base, "/"),
		hc:   &http.Client{Timeout: 800 * time.Millisecond},
	}
}

// GetCompanionSnapshot 读取会话范围的快照。
func (c *Client) GetCompanionSnapshot(ctx context.Context, matchID, sessionID string) (*Snapshot, error) {
	u := fmt.Sprintf("%s/v1/matches/%s/companion-snapshot?session_id=%s",
		c.base, url.PathEscape(matchID), url.QueryEscape(sessionID))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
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

	var s Snapshot
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20)).Decode(&s); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	if s.SnapshotVersion == "" {
		return nil, fmt.Errorf("%w: snapshot_version 缺失", ErrUnavailable)
	}
	return &s, nil
}
