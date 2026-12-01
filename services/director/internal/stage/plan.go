package stage

import (
	"crypto/rand"
	"encoding/hex"
	"time"
)

// Plan 是一份表演计划（52 §4.4、§5.4）。
//
// 由服务端签发，客户端不得自行拼装或改写。缺字段即无效。
type Plan struct {
	PresentationID      string `json:"presentation_id"`
	SessionID           string `json:"session_id"`
	ControlVersion      int    `json:"control_version"`
	FactSnapshotVersion string `json:"fact_snapshot_version"`
	StageState          string `json:"stage_state"`
	ActionID            string `json:"action_id"`
	Intensity           string `json:"intensity"`
	MaxDurationMS       int    `json:"max_duration_ms"`
	ExpiresAt           string `json:"expires_at"`
	Fallback            string `json:"fallback"`
	State               string `json:"state"`
}

// PlanTTL 是计划的额外网络余量：动作时长之外再给这么多，超过即作废。
const PlanTTL = 2000 * time.Millisecond

// Issue 签发一份计划。expires_at = 现在 + 动作时长 + 网络余量。
func Issue(sessionID string, act *Action, state State, controlVersion int, factVersion string, now time.Time) *Plan {
	ttl := time.Duration(act.MaxDuration)*time.Millisecond + PlanTTL
	return &Plan{
		PresentationID:      newPresentationID(),
		SessionID:           sessionID,
		ControlVersion:      controlVersion,
		FactSnapshotVersion: factVersion,
		StageState:          string(state),
		ActionID:            act.ID,
		Intensity:           string(act.Intensity),
		MaxDurationMS:       act.MaxDuration,
		ExpiresAt:           now.Add(ttl).UTC().Format(time.RFC3339),
		Fallback:            act.Fallback,
		State:               string(state),
	}
}

// Complete 判断计划字段是否齐全；缺任一项即视为无效计划。
func (p *Plan) Complete() bool {
	return p != nil &&
		p.PresentationID != "" &&
		p.SessionID != "" &&
		p.ControlVersion > 0 &&
		p.FactSnapshotVersion != "" &&
		p.StageState != "" &&
		p.ActionID != "" &&
		p.ExpiresAt != "" &&
		p.Fallback != ""
}

// Eligibility 是端侧核对所需的当前条件。
type Eligibility struct {
	SessionActive         bool
	CurrentControlVersion int
	Visibility            Visibility
	LowMotion             bool
	FactVersion           string
	UserBusy              bool
	AssetsReady           bool
	ActionInCatalog       bool
}

// CheckEligibility 逐条核对八项资格（52 §5.2）。
//
// 返回 (true, "") 表示可以播放；否则返回 false 与原因。
// 客户端播放前必须跑一次，服务端签发前也跑一次。
func CheckEligibility(p *Plan, now time.Time, e Eligibility) (bool, string) {
	if !p.Complete() {
		return false, "plan_incomplete"
	}
	exp, err := time.Parse(time.RFC3339, p.ExpiresAt)
	if err != nil || !now.Before(exp) {
		return false, "expired"
	}
	if !e.SessionActive {
		return false, "session_inactive"
	}
	if e.CurrentControlVersion != p.ControlVersion {
		return false, "control_version_changed"
	}
	if e.Visibility == Hidden || e.Visibility == Closed {
		return false, "visibility_hidden"
	}
	if e.LowMotion && p.Intensity != string(IntensityL0) {
		return false, "low_motion"
	}
	if e.FactVersion != "" && e.FactVersion != p.FactSnapshotVersion {
		return false, "fact_version_changed"
	}
	if e.UserBusy {
		return false, "user_busy"
	}
	if !e.AssetsReady {
		return false, "asset_unavailable"
	}
	if !e.ActionInCatalog {
		return false, "action_not_in_catalog"
	}
	return true, ""
}

// newPresentationID 生成计划标识。
func newPresentationID() string {
	buf := make([]byte, 8)
	if _, err := rand.Read(buf); err != nil {
		return "pres-unknown"
	}
	return "pres-" + hex.EncodeToString(buf)
}
