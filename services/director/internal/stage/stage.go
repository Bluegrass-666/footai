// Package stage 维护"角色此刻在不在屏幕上"。
//
// 约束（52 号 §3、CP5a 施工设计 design.md）：
//   - 三档：hidden / static / compact；closed 由会话边界派生，不落库；
//   - 可见性只是呈现条件，不写入偏好、许可或关系状态；
//   - 切换本地先生效，服务端只负责收敛与版本。
package stage

import "errors"

// Visibility 是三档可见性。
type Visibility string

// 三档 + 一个派生值。
const (
	Hidden  Visibility = "hidden"
	Static  Visibility = "static"
	Compact Visibility = "compact"
	// Closed 不落库：会话结束或删除时由读取派生。
	Closed Visibility = "closed"
)

// 派生来源。
const (
	FromSelf          = "self"
	FromSharedDisplay = "shared_display"
	FromEnded         = "ended"
	FromDeleted       = "deleted"
)

// 降级原因类别。
const (
	ReasonSharedDisplay   = "shared_display"
	ReasonSessionEnded    = "session_ended"
	ReasonSessionDeleted  = "session_deleted"
	ReasonComponentFailed = "component_failed"
)

// 错误。
var (
	// ErrInvalidVisibility 表示写入的不是三档之一。
	ErrInvalidVisibility = errors.New("invalid stage visibility")
	// ErrVersionConflict 表示期望版本落后。
	ErrVersionConflict = errors.New("stage version conflict")
	// ErrStageClosed 表示会话已结束或删除，不再接受写入。
	ErrStageClosed = errors.New("stage closed")
	// ErrInvalidCharacter 表示写入的角色不在可选清单内。
	ErrInvalidCharacter = errors.New("invalid stage character")
	// ErrEmptyUpdate 表示既没给可见性也没给角色。
	ErrEmptyUpdate = errors.New("empty stage update")
)

// Selectable 判断一个取值能否被用户选择（closed 只能派生）。
func Selectable(v Visibility) bool {
	return v == Hidden || v == Static || v == Compact
}

// Derive 把存储的三档与会话条件合成为当前可见性。
//
// 顺序即优先级：删除 > 结束 > 共享显示 > 用户选择。
// 派生只向更保守方向走，任何分支都不会把用户选择放得更大。
func Derive(stored Visibility, sessionState, displayMode, visibilityProfile string) (Visibility, string) {
	switch sessionState {
	case "deleted":
		return Closed, FromDeleted
	case "ended", "expired":
		return Closed, FromEnded
	}
	if displayMode == "shared" || visibilityProfile == "shared" {
		return Hidden, FromSharedDisplay
	}
	if !Selectable(stored) {
		return Static, FromSelf
	}
	return stored, FromSelf
}
