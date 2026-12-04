// Package source 从 gateway 与 facts 读取判定输入。
//
// 只取现有接口已经暴露的字段，不跨域读表（施工设计 E1-D7）：
//   - gateway：会话档位、控制版本、静音与结束状态；最近一次显式观察的时间
//   - facts：公开快照的版本与完整性
//
// 本包不缓存、不推断观看进度；取不到观察时调用方按"未知"处理。
package source

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// Client 是本机服务的最小读客户端。
type Client struct {
	GatewayBase string
	FactsBase   string
	HTTP        *http.Client
}

// New 建立读客户端；两个地址都必须是本机开发地址。
func New(gatewayBase, factsBase string) *Client {
	return &Client{
		GatewayBase: gatewayBase,
		FactsBase:   factsBase,
		HTTP:        &http.Client{Timeout: 5 * time.Second},
	}
}

// Session 是判定需要的会话字段子集。
type Session struct {
	SessionID         string    `json:"session_id"`
	MatchID           string    `json:"match_id"`
	State             string    `json:"state"`
	Quiet             bool      `json:"quiet"`
	TextOnly          bool      `json:"text_only"`
	LowMotion         bool      `json:"low_motion"`
	AllowProactive    bool      `json:"allow_proactive"`
	ProactiveKinds    []string  `json:"proactive_kinds"`
	DisplayMode       string    `json:"display_mode"`
	VisibilityProfile string    `json:"visibility_profile"`
	SpoilerMode       string    `json:"spoiler_mode"`
	ControlVersion    int       `json:"control_version"`
	LastSeenAt        time.Time `json:"last_seen_at"`
	// SupportedSide 是本场「我的主队」：home/away；未选为 nil。
	SupportedSide *string `json:"supported_side"`
}

// Snapshot 是判定需要的公开事实字段子集。
type Snapshot struct {
	MatchID      string `json:"match_id"`
	Version      int    `json:"version"`
	State        string `json:"state"`
	Completeness string `json:"completeness"`
}

// SafetyState 是运营暂停开关。
type SafetyState struct {
	Voice         bool  `json:"voice"`
	Action        bool  `json:"action"`
	Proactive     bool  `json:"proactive"`
	SafetyVersion int64 `json:"safety_version"`
}

// Safety 读取某场次的暂停开关。
func (c *Client) Safety(ctx context.Context, matchID string) (*SafetyState, error) {
	u := fmt.Sprintf("%s/v1/matches/%s/safety", strings.TrimRight(c.FactsBase, "/"), url.PathEscape(matchID))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	httpx.PropagateRequestID(ctx, req)
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("facts safety status %d", resp.StatusCode)
	}
	var s SafetyState
	if err := json.NewDecoder(resp.Body).Decode(&s); err != nil {
		return nil, err
	}
	return &s, nil
}

type observation struct {
	CreatedAt time.Time `json:"created_at"`
}

type observationList struct {
	Observations []observation `json:"observations"`
}

// Session 读取本场会话；watchSession 用于私人接口的会话头。
func (c *Client) Session(ctx context.Context, sessionID, watchSession string) (*Session, error) {
	var sess Session
	if err := c.get(ctx, c.GatewayBase+"/v1/watch-sessions/"+sessionID, watchSession, &sess); err != nil {
		return nil, err
	}
	return &sess, nil
}

// SessionState 读取会话但不刷新 last_seen_at（gateway 的只读端点）。
func (c *Client) SessionState(ctx context.Context, sessionID, watchSession string) (*Session, error) {
	var sess Session
	if err := c.get(ctx, c.GatewayBase+"/v1/watch-sessions/"+sessionID+"/state", watchSession, &sess); err != nil {
		return nil, err
	}
	return &sess, nil
}

// CompanionSnapshot 是会话范围的事实快照（尊重可见性）。
type CompanionSnapshot struct {
	MatchID         string `json:"match_id"`
	SnapshotVersion string `json:"snapshot_version"`
	Visibility      string `json:"visibility"`
	State           string `json:"state"`
	Score           struct {
		Home *int `json:"home"`
		Away *int `json:"away"`
	} `json:"score"`
	RecentEvents []struct {
		EventKey string `json:"event_key"`
		Kind     string `json:"kind"`
		Status   string `json:"status"`
		Minute   *int   `json:"minute"`
	} `json:"recent_events"`
	RecentChanges []RecentChange `json:"recent_changes"`
}

// RecentChange 是有界变更列表项，含已确认、已更正与已撤回。
type RecentChange struct {
	EventKey string       `json:"event_key"`
	Slot     string       `json:"slot"`
	Kind     string       `json:"kind"`
	Status   string       `json:"status"`
	Minute   *int         `json:"minute"`
	Team     *string      `json:"team"`
	Detail   *EventDetail `json:"detail"`
	Position int64        `json:"position"`
}

// EventDetail 是事件的最小公开详情。
type EventDetail struct {
	Card      string `json:"card"`
	Player    string `json:"player"`
	Assist    string `json:"assist"`
	Phase     string `json:"phase"`
	Half      int    `json:"half"`
	PlayerIn  string `json:"player_in"`
	PlayerOut string `json:"player_out"`
	Decision  string `json:"decision"`
}

// CompanionFacts 读取会话范围快照；不可用时返回错误，调用方按不主动处理。
func (c *Client) CompanionFacts(ctx context.Context, matchID, sessionID string) (*CompanionSnapshot, error) {
	u := fmt.Sprintf("%s/v1/matches/%s/companion-snapshot?session_id=%s",
		strings.TrimRight(c.FactsBase, "/"), url.PathEscape(matchID), url.QueryEscape(sessionID))
	var sn CompanionSnapshot
	if err := c.get(ctx, u, "", &sn); err != nil {
		return nil, err
	}
	return &sn, nil
}

// Snapshot 读取公开快照。
func (c *Client) Snapshot(ctx context.Context, matchID string) (*Snapshot, error) {
	var sn Snapshot
	if err := c.get(ctx, c.FactsBase+"/v1/matches/"+matchID+"/snapshot", "", &sn); err != nil {
		return nil, err
	}
	return &sn, nil
}

// LatestObservationAt 返回最近一次显式观察的时间。
//
// 观察只让本会话的前沿单向前移，所以取最大值；没有观察时 ok 为 false，
// 调用方必须按"未知"处理，不得推断。
func (c *Client) LatestObservationAt(ctx context.Context, sessionID, watchSession string) (time.Time, bool, error) {
	var list observationList
	if err := c.get(ctx, c.GatewayBase+"/v1/watch-sessions/"+sessionID+"/observations", watchSession, &list); err != nil {
		return time.Time{}, false, err
	}
	var latest time.Time
	for _, o := range list.Observations {
		if o.CreatedAt.After(latest) {
			latest = o.CreatedAt
		}
	}
	return latest, !latest.IsZero(), nil
}

func (c *Client) get(ctx context.Context, url, watchSession string, out any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	httpx.PropagateRequestID(ctx, req)
	if watchSession != "" {
		req.Header.Set("X-Watch-Session", watchSession)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return fmt.Errorf("请求 %s 失败: %w", url, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("请求 %s 返回 %d", url, resp.StatusCode)
	}
	return json.NewDecoder(resp.Body).Decode(out)
}
