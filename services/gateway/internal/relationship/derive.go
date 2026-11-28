// Package relationship 计算关系状态。
//
// 关系状态不是角色对人的评价，也不是可以攒出来的分数（51 号 §2.1）：
// 它只记录"当前可以使用哪些已被用户明确许可的能力"。
//
// 因此这里没有存储、没有历史、没有等级字段——只有一次纯函数计算：
// 同样的许可集合，永远得到同一个状态与同一份能力清单。
package relationship

import (
	"sort"
	"time"
)

// 状态取值。术语名只用于服务内部与门禁断言，用户端不得显示。
const (
	StateInitial        = "initial"
	StateCalibrated     = "calibrated"
	StateSharedWatching = "shared_watching"
)

// 卡片类型。
const (
	TypeExpression = "expression_preference"
	TypeMatch      = "match_preference"
)

// Card 是派生所需的许可卡事实。
//
// Active 表示"此刻生效"：已撤回、已暂停、已到期都为 false。
type Card struct {
	Type      string
	Scope     string
	Active    bool
	ExpiresAt *time.Time
}

// Result 是一次派生的结果。
type Result struct {
	State        string    `json:"state"`
	Capabilities []string  `json:"active_capabilities"`
	NeedsReview  []string  `json:"needs_review"`
	EvaluatedAt  time.Time `json:"evaluated_at"`
}

// Derive 按固定顺序判定状态，命中即停：
//
//	shared_watching  至少一张观赛许可生效
//	calibrated       至少一张表达许可生效
//	initial          其余（含全部撤回、全部到期）
//
// 升级只看生效许可，不看场次数、停留时长、对话长度或沉默；
// 降级因此自然发生：许可一撤，状态自己掉下去，不需要额外的降级写路径。
func Derive(cards []Card, now time.Time) Result {
	seen := map[string]bool{}
	capabilities := make([]string, 0, len(cards))
	needsReview := make([]string, 0, len(cards))
	hasExpression := false
	hasMatch := false

	for _, c := range cards {
		if !c.Active || c.Scope == "" {
			continue
		}
		switch c.Type {
		case TypeExpression:
			hasExpression = true
		case TypeMatch:
			hasMatch = true
		default:
			continue
		}
		if !seen[c.Scope] {
			seen[c.Scope] = true
			capabilities = append(capabilities, c.Scope)
		}
		if c.ExpiresAt == nil {
			needsReview = append(needsReview, c.Scope)
		}
	}

	sort.Strings(capabilities)
	sort.Strings(needsReview)

	state := StateInitial
	switch {
	case hasMatch:
		state = StateSharedWatching
	case hasExpression:
		state = StateCalibrated
	}

	return Result{
		State:        state,
		Capabilities: capabilities,
		NeedsReview:  needsReview,
		EvaluatedAt:  now.UTC(),
	}
}
