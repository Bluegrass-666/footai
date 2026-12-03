// Package eligibility 实现"这句话现在能不能说"的判定。
//
// 48 号 §8 与施工设计 §5–§6：
//   - 输入只允许：事实状态与版本、比赛时间、会话档位、控制版本、用户显式观察、
//     来源健康与时序预算；设备行为与其它会话的数据不参与判定
//   - 输出是动作枚举，不是文案：deliver / hold / silent / replace / cancel /
//     need_user_confirmation
//   - 未确认、冲突、已撤回一律不表达；判断不了是否已看到时一律不主动表达
//   - 结束与删除优先于一切表达
//
// 本包不访问数据库、不读环境变量、不生成任何面向用户的文本。
package eligibility

import "time"

// Decision 是判定输出。它描述动作，不描述话术。
type Decision string

const (
	Deliver              Decision = "deliver"
	Hold                 Decision = "hold"
	Silent               Decision = "silent"
	Replace              Decision = "replace"
	Cancel               Decision = "cancel"
	NeedUserConfirmation Decision = "need_user_confirmation"
)

// Mode 是会话的防剧透档位（48 §2.4）。
type Mode string

const (
	Strict   Mode = "strict"
	Balanced Mode = "balanced"
	Fast     Mode = "fast"
)

// Status 是事实的确认态；候选不属于可表达的输入。
type Status string

const (
	Confirmed  Status = "confirmed"
	Waiting    Status = "waiting"
	Conflicted Status = "conflicted"
	Retracted  Status = "retracted"
)

// FrontierSource 说明观看前沿从哪来；来源本身就是可审查信息。
type FrontierSource string

const (
	FromObservation FrontierSource = "explicit_observation"
	FromSession     FrontierSource = "session_default"
	Unknown         FrontierSource = "unknown"
)

// State 是会话状态；结束与删除优先于任何表达。
type State string

const (
	StateActive  State = "active"
	StatePaused  State = "paused"
	StateEnded   State = "ended"
	StateDeleted State = "deleted"
)

// Class 决定一条表达过期后的处理方式（48 §8.3）。
type Class string

const (
	ClassControl Class = "control"
	ClassStatus  Class = "status"
	ClassKeyFact Class = "key_fact"
	ClassAmbient Class = "ambient"
)

// Frontier 是本会话"已知已看"的保守上界。
//
// 只存上界与来源，不存区间：区间一旦入库就具备重建观看进度的能力（48 §1.4）。
type Frontier struct {
	At     time.Time
	Source FrontierSource
}

// Input 是一次判定的全部输入。缺必需项时判定为 hold，不做任何猜测。
type Input struct {
	SessionID string
	MatchID   string

	Status      Status
	FactVersion int
	OccurredAt  time.Time // 可信比赛时间；零值表示时间语义缺失
	ConfirmedAt time.Time // 通过确认门槛的时刻

	Mode           Mode
	ControlVersion int
	State          State
	Quiet          bool

	// Proactive 表示这次判定用于主动提醒；ProactiveAllowed 是会话级授权。
	// 未授权时主动提醒一律 hold，不影响用户主动提问的判定。
	Proactive        bool
	ProactiveAllowed bool

	Frontier      Frontier
	SourceHealthy bool

	// HasPendingReplacement 表示同一槽位已有未送达的旧版本（48 §5.4）。
	HasPendingReplacement bool
	// Class 用于决定过期处理；缺省按关键事实处理。
	Class Class
	// ExpiresAt 是这条表达的时效截止；零值表示不设时效。
	ExpiresAt time.Time

	Now time.Time
}

// Result 是判定结果。Missing 列出缺失的必需输入，供记录复查。
type Result struct {
	Decision Decision
	Reason   string
	Missing  []string
}

// Evaluate 是纯函数：同一输入必然得到同一结果。
func Evaluate(in Input, cfg Config) Result {
	if missing := in.missingInputs(); len(missing) > 0 {
		return Result{Decision: Hold, Reason: "missing_input", Missing: missing}
	}

	// 用户控制优先于表达交付（48 §6.3）：结束、删除、静音都取消排队表达。
	if in.State == StateEnded || in.State == StateDeleted {
		return Result{Decision: Cancel, Reason: "control_cancel"}
	}
	if in.Quiet {
		return Result{Decision: Cancel, Reason: "muted"}
	}
	if in.Proactive && !in.ProactiveAllowed {
		return Result{Decision: Hold, Reason: "proactive_not_allowed"}
	}

	// 事实本身不足以引用时，任何确定性表达都不允许（48 §2.3）。
	switch in.Status {
	case Retracted:
		return Result{Decision: Cancel, Reason: "fact_retracted"}
	case Waiting:
		return Result{Decision: Hold, Reason: "fact_waiting"}
	case Conflicted:
		return Result{Decision: Hold, Reason: "fact_conflicted"}
	}

	if in.OccurredAt.IsZero() {
		return Result{Decision: Hold, Reason: "time_unknown"}
	}
	if !in.SourceHealthy {
		return Result{Decision: Hold, Reason: "source_unavailable"}
	}
	if in.HasPendingReplacement {
		return Result{Decision: Replace, Reason: "superseded"}
	}

	// 时效只作用于表达；控制类动作不受时效影响（48 §8.3）。
	if !in.ExpiresAt.IsZero() && !in.Now.Before(in.ExpiresAt) {
		return Result{Decision: OnExpiry(in.class()), Reason: expiryReason(in.class())}
	}

	return EvaluateMode(in, cfg)
}

// EvaluateMode 按档位给出动作。对未知一律保守（48 §2.3）。
func EvaluateMode(in Input, cfg Config) Result {
	switch in.Mode {
	case Strict:
		if in.Frontier.Source == Unknown || in.Frontier.At.IsZero() {
			return Result{Decision: NeedUserConfirmation, Reason: "frontier_unknown"}
		}
		if in.OccurredAt.After(in.Frontier.At) {
			return Result{Decision: Hold, Reason: "frontier_behind"}
		}
		return Result{Decision: Deliver, Reason: "fact_confirmed"}

	case Balanced:
		if in.ConfirmedAt.IsZero() {
			return Result{Decision: Hold, Reason: "window_open"}
		}
		if in.Now.Before(in.ConfirmedAt.Add(cfg.Window(Balanced))) {
			return Result{Decision: Hold, Reason: "window_open"}
		}
		return Result{Decision: Deliver, Reason: "window_elapsed"}

	case Fast:
		return Result{Decision: Deliver, Reason: "fact_confirmed"}
	}

	return Result{Decision: Hold, Reason: "mode_unknown"}
}

func (in Input) class() Class {
	if in.Class == "" {
		return ClassKeyFact
	}
	return in.Class
}

func (in Input) missingInputs() []string {
	var missing []string
	if in.SessionID == "" {
		missing = append(missing, "session_id")
	}
	if in.MatchID == "" {
		missing = append(missing, "match_id")
	}
	if in.FactVersion <= 0 {
		missing = append(missing, "fact_version")
	}
	if in.ControlVersion <= 0 {
		missing = append(missing, "control_version")
	}
	if !validMode(in.Mode) {
		missing = append(missing, "spoiler_mode")
	}
	if !validStatus(in.Status) {
		missing = append(missing, "fact_status")
	}
	if in.Now.IsZero() {
		missing = append(missing, "now")
	}
	return missing
}

func validMode(m Mode) bool {
	switch m {
	case Strict, Balanced, Fast:
		return true
	}
	return false
}

func validStatus(s Status) bool {
	switch s {
	case Confirmed, Waiting, Conflicted, Retracted:
		return true
	}
	return false
}

func expiryReason(c Class) string {
	switch c {
	case ClassAmbient:
		return "expired_ambient"
	case ClassStatus:
		return "expired_status"
	}
	return "expired"
}
