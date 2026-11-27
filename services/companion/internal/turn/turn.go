// Package turn 定义陪看回合的状态机。
//
// 约束（施工设计 §4.2）：
//   - cancelled 可以从任何非终态进入，且不可逆；
//   - 生成完成不等于有呈现资格，呈现前要重新核对控制版本与快照版本；
//   - 终态只有四类：presented / rejected / degraded / cancelled。
package turn

import "fmt"

// State 是回合的实现态名。
type State string

// 实现态。与 docs 里的用户文案一一对应，见施工设计 §4.2。
const (
	StateReceived     State = "received"
	StateDeciding     State = "deciding"
	StateAwaitingFact State = "awaiting_fact"
	StatePlanning     State = "planning"
	StateGenerating   State = "generating"
	StateTextReady    State = "text_ready"
	StatePresented    State = "presented"
	StateRejected     State = "rejected"
	StateDegraded     State = "degraded"
	StateCancelled    State = "cancelled"
)

// allowed 是合法的状态迁移。未列出的迁移一律拒绝，不做事后补偿。
var allowed = map[State]map[State]bool{
	StateReceived:     {StateDeciding: true, StateCancelled: true},
	StateDeciding:     {StateAwaitingFact: true, StatePlanning: true, StateCancelled: true},
	StateAwaitingFact: {StatePresented: true, StateCancelled: true},
	StatePlanning:     {StateGenerating: true, StateRejected: true, StateCancelled: true},
	StateGenerating:   {StateTextReady: true, StateDegraded: true, StateCancelled: true},
	StateTextReady:    {StatePresented: true, StateCancelled: true},
}

// CanTransition 判断一次状态迁移是否合法。
func CanTransition(from, to State) bool {
	if from == to {
		return false
	}
	return allowed[from][to]
}

// IsTerminal 判断是否已经停机。终态不能再进入任何其它状态。
func IsTerminal(s State) bool {
	switch s {
	case StatePresented, StateRejected, StateDegraded, StateCancelled:
		return true
	}
	return false
}

// CanCancel 判断该状态是否还能被取消。终态返回 false，用于取消幂等。
func CanCancel(s State) bool { return !IsTerminal(s) }

// Validate 校验迁移并返回可读错误，便于 handler 映射成 409。
func Validate(from, to State) error {
	if IsTerminal(from) {
		return fmt.Errorf("turn already terminal: %s", from)
	}
	if !CanTransition(from, to) {
		return fmt.Errorf("illegal transition: %s -> %s", from, to)
	}
	return nil
}

// NeedsPresentationCheck 表示进入该状态前必须重新核对控制与快照版本。
func NeedsPresentationCheck(to State) bool {
	return to == StatePresented || to == StateTextReady
}
