// Package snapshot 组合会话级快照：会话属性 + facts 公开投影。
//
// 约束（48 §7.2、session-snapshot 规格）：
//   - 比分未知时为空，不得用 0:0 冒充；
//   - facts 不可达时降级为 unavailable，不返回上一次的值；
//   - 会话结束后返回终态且清空投递策略。
package snapshot

import (
	"context"
	"errors"
	"time"

	"example.com/football-companion/services/gateway/internal/factsclient"
)

// 事实状态枚举。
const (
	StatusConfirmed   = "confirmed"
	StatusWaiting     = "waiting"
	StatusConflicted  = "conflicted"
	StatusCorrected   = "corrected"
	StatusUnavailable = "unavailable"
)

// Session 是组合所需的最小会话属性。
type Session struct {
	ID          string
	MatchID     string
	State       string
	SpoilerMode string
}

// Score 是公开比分；未知时两个字段为空。
type Score struct {
	Home *int `json:"home"`
	Away *int `json:"away"`
}

// Response 是对外的会话快照。
type Response struct {
	SessionID       string                   `json:"session_id"`
	MatchID         string                   `json:"match_id"`
	State           string                   `json:"state"`
	FactStatus      string                   `json:"fact_status"`
	SnapshotVersion int                      `json:"snapshot_version"`
	Score           *Score                   `json:"score"`
	SpoilerMode     string                   `json:"spoiler_mode"`
	DeliveryPolicy  string                   `json:"delivery_policy"`
	Notice          string                   `json:"notice"`
	Safety          *factsclient.SafetyState `json:"safety,omitempty"`
	GeneratedAt     string                   `json:"generated_at"`
}

// Source 提供会话与事实两侧的只读数据。
type Source interface {
	Session(ctx context.Context, sessionID string) (*Session, error)
	Facts(ctx context.Context, matchID string) (*factsclient.Snapshot, error)
}

// Build 组装快照。factsErr 非空表示事实侧不可用。
func Build(sess *Session, facts *factsclient.Snapshot, factsErr error, now time.Time) Response {
	resp := Response{
		SessionID:   sess.ID,
		MatchID:     sess.MatchID,
		State:       sess.State,
		SpoilerMode: sess.SpoilerMode,
		GeneratedAt: now.UTC().Format(time.RFC3339),
	}

	// 会话已结束或已删除：只给终态，不给可送达内容。
	if sess.State != "active" && sess.State != "paused" {
		resp.FactStatus = StatusUnavailable
		resp.DeliveryPolicy = ""
		resp.Notice = "本场已经结束，不再有新的投递。"
		return resp
	}

	if factsErr != nil || facts == nil {
		resp.FactStatus = StatusUnavailable
		resp.DeliveryPolicy = policyFor(sess.SpoilerMode)
		resp.Notice = "比赛状态暂时不可用，我不会猜。"
		return resp
	}

	resp.Safety = facts.Safety
	resp.SnapshotVersion = facts.Version
	resp.FactStatus = mapCompleteness(facts.Completeness, facts.State)
	// 比分只在已确认时给出；未知一律留空，不用 0:0 冒充。
	if resp.FactStatus == StatusConfirmed {
		resp.Score = &Score{Home: facts.ScoreHome, Away: facts.ScoreAway}
	}
	resp.DeliveryPolicy = policyFor(sess.SpoilerMode)
	resp.Notice = noticeFor(sess.SpoilerMode, resp.FactStatus)
	return resp
}

func mapCompleteness(completeness, state string) string {
	switch completeness {
	case "confirmed":
		return StatusConfirmed
	case "conflicted":
		return StatusConflicted
	case "corrected":
		return StatusCorrected
	case "retracted":
		// 撤回后比分不再是当前结论。
		return StatusWaiting
	}
	switch state {
	case "confirmed":
		return StatusConfirmed
	case "conflicted":
		return StatusConflicted
	case "unavailable":
		return StatusUnavailable
	}
	return StatusWaiting
}

func policyFor(mode string) string {
	switch mode {
	case "balanced":
		return "deliver_low_disturbance"
	case "fast":
		return "deliver_confirmed_only"
	default:
		return "hold_key_events"
	}
}

func noticeFor(mode, status string) string {
	if status == StatusWaiting || status == StatusConflicted || status == StatusUnavailable {
		return "这条信息仍在确认中，我不会把它当作结论。"
	}
	switch mode {
	case "fast":
		return "已确认的更新会尽快告诉你；这只是更早收到更新，不代表我知道你的转播位置。"
	case "balanced":
		return "已确认的关键事件会按你的设置处理；我无法看到你的画面。"
	default:
		return "关键事件会等你主动查看或提问后再展示。"
	}
}

// ErrSessionNotFound 由调用方映射为 404。
var ErrSessionNotFound = errors.New("session not found")
