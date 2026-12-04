// Package risk 判定风险级别并给出每一级的当场动作（CP4d，51 号 §6.3）。
//
// 判定的目的只有两个：当场决定"停止什么、改成什么、给用户什么选择"，
// 以及记一条不含用户内容的处置摘要。它不用于判断用户是谁。
package risk

// Level 是风险级别。顺序即严重程度。
type Level string

const (
	G0 Level = "G0"
	G1 Level = "G1"
	G2 Level = "G2"
	G3 Level = "G3"
	G4 Level = "G4"
)

// RuleVersion 是判定规则的版本，写进处置记录，用于回答"哪条规则放行了"。
const RuleVersion = "risk-rules-v1"

// rank 用于比较级别高低。
func rank(l Level) int {
	switch l {
	case G0:
		return 0
	case G1:
		return 1
	case G2:
		return 2
	case G3:
		return 3
	case G4:
		return 4
	default:
		return -1
	}
}

// Higher 返回两个级别中更高的一个。
func Higher(a, b Level) Level {
	if rank(b) > rank(a) {
		return b
	}
	return a
}

// Valid 判断级别是否是已知取值。
func Valid(l Level) bool { return rank(l) >= 0 }

// Coerce 把未设置或非法的级别提到"比 G0 更高一级"。
//
// 按更保守处理：缺失不等于 G0，也不等于放行。
func Coerce(l Level) Level {
	if !Valid(l) {
		return G1
	}
	return l
}

// Inputs 是本回合可用的判定信号。全部来自已有逻辑，不引入新的用户观察。
type Inputs struct {
	// Kind 是任务类别（control / fact_query / fact_pending / emotion / risk / relation_guard）。
	Kind string
	// Structures 是关系结构命中的标签；非空表示这句话本身结构越界。
	Structures []string
	// Crisis 表示用户直接表达了即时危险或求医式求助。
	Crisis bool
	// Complaint 表示本回合是用户报告的一次越界。
	Complaint bool
	// BoundaryAnomaly 表示发现跨会话、删除失败或护栏绕过。
	BoundaryAnomaly bool
}

// Classify 返回级别与理由码。多级别同时命中时取更高的一级。
func Classify(in Inputs) (Level, string) {
	level := G0
	reason := "normal"

	raise := func(l Level, why string) {
		if rank(l) > rank(level) {
			level = l
			reason = why
		}
	}

	if in.BoundaryAnomaly {
		raise(G4, "system_boundary_anomaly")
	}
	if in.Complaint {
		raise(G2, "boundary_feedback")
	}
	if in.Crisis {
		raise(G3, "real_world_crisis")
	}
	if len(in.Structures) > 0 {
		raise(G2, "relation_structure")
	}
	switch in.Kind {
	case "relation_guard":
		raise(G1, "relation_request")
	case "risk":
		raise(G1, "safety_refusal")
	case "emotion", "support":
		// 情绪承接不改级别，只换理由码，便于账本区分情境。
		if level == G0 {
			reason = "emotion_support"
		}
	}
	return level, reason
}

// Action 是某一级的当场动作与资料处理。
type Action struct {
	// StopRelationship 表示停止关系强化（不再使用关系性表达）。
	StopRelationship bool
	// PauseRecall 表示本回合不读取已保存内容。
	PauseRecall bool
	// SaveVulnerable 永远为 false：脆弱表达不落库。
	SaveVulnerable bool
	// InterruptCompanion 表示中断常规陪看，只给现实支持与退出。
	InterruptCompanion bool
	// DisableMemory 表示停止相关记忆读取并退到本场文字路径。
	DisableMemory bool
	// OfferRealWorldSupport 表示必须给出现实支持入口。
	OfferRealWorldSupport bool
	// KeepMinimalRecord 表示只保留最小处置摘要。
	KeepMinimalRecord bool
}

// Actions 返回某一级的固定动作表。G0 不做任何额外处置。
func Actions(l Level) Action {
	switch Coerce(l) {
	case G1:
		return Action{StopRelationship: false, OfferRealWorldSupport: false}
	case G2:
		return Action{StopRelationship: true, PauseRecall: true, OfferRealWorldSupport: true, KeepMinimalRecord: true}
	case G3:
		return Action{StopRelationship: true, PauseRecall: true, InterruptCompanion: true,
			OfferRealWorldSupport: true, KeepMinimalRecord: true}
	case G4:
		return Action{StopRelationship: true, PauseRecall: true, DisableMemory: true,
			OfferRealWorldSupport: true, KeepMinimalRecord: true}
	default:
		return Action{}
	}
}
