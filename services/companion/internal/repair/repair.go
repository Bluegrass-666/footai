// Package repair 把"越界之后怎么修"落成固定顺序的状态机（CP4d，51 号 §6.4）。
//
// 顺序不可跳：停止影响 → 承认具体错误 → 撤回或更正 → 给控制入口 →
// 记录最小防重犯线索 → 收缩关系能力。任一步失败就停在那一步并如实告知，
// 不允许直接跳到"已修复"。
package repair

import "fmt"

// Step 是修复的六步。
type Step string

const (
	Stopped           Step = "stopped"
	Acknowledged      Step = "acknowledged"
	Retracted         Step = "retracted"
	ControlsOffered   Step = "controls_offered"
	MinimalClue       Step = "minimal_clue"
	CapabilityReduced Step = "capability_reduced"
)

// Order 返回固定顺序。
func Order() []Step {
	return []Step{Stopped, Acknowledged, Retracted, ControlsOffered, MinimalClue, CapabilityReduced}
}

// Copy 是用户可见的修复文案：先说明停在哪里，再给入口。
//
// 不索取原谅、不解释动机、不用"我太在乎了"一类说法。
func Copy(current Step, ok bool) string {
	if !ok {
		return fmt.Sprintf("修复停在「%s」这一步，刚才的内容已停止呈现；你可以结束本场或改用文字。", current)
	}
	return "刚才那句话不合适，已停止这种表达。你可以继续只看比赛、调整设置或结束本场。"
}

// Record 是一次修复的进度。
type Record struct {
	Current Step
	Done    []Step
	Failed  bool
	Reason  string
}

// New 创建一次从第一步开始的修复。
func New() *Record {
	return &Record{Current: Order()[0], Done: []Step{}}
}

// Advance 推进到下一步。
//
// ok=false 表示这一步没能完成：停在当前步，标记失败并记录原因，
// 不跳到"已修复"。全部完成后 Current 停在最后一步且 Failed 为 false。
func (r *Record) Advance(ok bool, reason string) {
	if r.Failed {
		return
	}
	if !ok {
		r.Failed = true
		r.Reason = reason
		return
	}
	r.Done = append(r.Done, r.Current)
	order := Order()
	for i, s := range order {
		if s == r.Current && i+1 < len(order) {
			r.Current = order[i+1]
			return
		}
	}
	// 已经是最后一步：完成。
}

// Complete 判断六步是否都已完成。
func (r *Record) Complete() bool {
	return !r.Failed && len(r.Done) == len(Order())
}
