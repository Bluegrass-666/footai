// Package turn 定义语音回合的状态与合法转换。
//
// 约束（49 号方案 §2.2 / §3.2，施工设计 §4.2）：
//   - 没有用户主动开始就没有 active 回合；
//   - 停止、取消的优先级高于识别与后续动作；
//   - 终态不可复活；过期回合不能续传，只能重新开始一轮。
package turn

import "errors"

// 回合状态。
const (
	StateCreated   = "created"
	StateActive    = "active"
	StateSealing   = "sealing"
	StateReview    = "review"
	StateUncertain = "uncertain"
	StateCancelled = "cancelled"
	StateFailed    = "failed"
	StateExpired   = "expired"
)

// ErrIllegalTransition 表示一次不合法的状态转换。
var ErrIllegalTransition = errors.New("illegal turn transition")

// allowed 是可从某状态前往的下一批状态。终态不出现在键里。
var allowed = map[string]map[string]bool{
	StateCreated:   {StateActive: true, StateCancelled: true, StateExpired: true},
	StateActive:    {StateSealing: true, StateCancelled: true, StateFailed: true, StateExpired: true},
	StateSealing:   {StateReview: true, StateUncertain: true, StateFailed: true, StateCancelled: true},
	StateReview:    {StateCancelled: true},
	StateUncertain: {StateCancelled: true},
}

// CanTransition 判断状态转换是否合法。同状态视为幂等，返回 true。
func CanTransition(from, to string) bool {
	if from == to {
		return true
	}
	return allowed[from][to]
}

// CanAcceptFrames 只有 active 回合可以接收音频分段。
func CanAcceptFrames(state string) bool { return state == StateActive }

// IsTerminal 判断回合是否已不可复活。
func IsTerminal(state string) bool {
	switch state {
	case StateCancelled, StateFailed, StateExpired:
		return true
	}
	return false
}

// CanSeal 只有 active 回合可以封口。
func CanSeal(state string) bool { return state == StateActive }
