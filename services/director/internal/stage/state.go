package stage

// State 是表演状态（52 号 §4.1）。
//
// 首轮可达：baseline / awaiting / user_turn / quiet / closing / degraded。
// reaction 保留定义但不可达：它的合法输入（已确认且允许的短反应）要等动作门
// 放行 L2 动作，在那之前任何输入都不会推导出它。
type State string

// 七种状态。
const (
	StateBaseline State = "baseline"
	StateFocus    State = "focus"
	StateReaction State = "reaction"
	StateAwaiting State = "awaiting"
	StateUserTurn State = "user_turn"
	StateQuiet    State = "quiet"
	StateClosing  State = "closing"
	StateDegraded State = "degraded"
)

// FactState 是快照的确认状态，只取四种可解释取值。
type FactState string

// 四种事实状态 + 未知。
const (
	FactConfirmed FactState = "confirmed"
	FactPending   FactState = "pending"
	FactConflict  FactState = "conflict"
	FactCorrected FactState = "corrected"
	FactUnknown   FactState = "unknown"
)

// Control 是推导状态所需的会话条件。
type Control struct {
	ControlVersion int
	Ended          bool
	// SpoilerStrict 表示本场防剧透档位为严格保护：舞台一律安静。
	SpoilerStrict bool
	// UserObserved 表示用户刚在本场说过自己看到了什么。
	UserObserved bool
	Quiet        bool
	TextOnly     bool
	LowMotion    bool
	Visibility   Visibility
}

// DeriveState 按固定优先级推导表演状态。
//
// 顺序：结束 > 严格保护 > 安静/仅文字/低动态/隐藏 > 用户观察或输入 > 待确认或冲突 > 已更正 > 基线。
// 严格保护压过用户观察：防剧透是用户做出的更强约束。
// 只读上述输入：不读候选事实、不读使用时长、不读任何跨场信号。
func DeriveState(c Control, fact FactState, userBusy bool) State {
	if c.Ended {
		return StateClosing
	}
	if c.SpoilerStrict {
		return StateQuiet
	}
	if c.Quiet || c.TextOnly || c.LowMotion || c.Visibility == Hidden || c.Visibility == Closed {
		return StateQuiet
	}
	if c.UserObserved || userBusy {
		return StateUserTurn
	}
	switch fact {
	case FactPending, FactConflict, FactUnknown:
		// 未知一律按等待处理：宁可等，不要演。
		return StateAwaiting
	case FactCorrected:
		// 更正期间停在等待：旧结论不能再被演一次。
		return StateAwaiting
	}
	return StateBaseline
}

// NormalizeFact 把 facts 服务的快照字段映射为 FactState。
//
// 未知一律当"待确认"处理：宁可等，不要演。
func NormalizeFact(state, completeness string) FactState {
	switch completeness {
	case "corrected", "retracted":
		return FactCorrected
	case "waiting":
		return FactPending
	case "conflicted":
		return FactConflict
	}
	switch state {
	case "confirmed":
		return FactConfirmed
	case "waiting":
		return FactPending
	case "conflicted":
		return FactConflict
	case "unavailable":
		return FactUnknown
	}
	return FactUnknown
}
