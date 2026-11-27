// Package asr 提供本轮唯一的识别实现：桩。
//
// 约束（施工设计 §7.4）：
//   - 桩走与真识别相同的接口边界，不在 handler 里直接返回；
//   - 三种模式由环境变量 VOICE_ASR_MODE 决定，不由请求参数决定；
//   - 桩响应必须带 Stub 标记，避免被当成真识别结果；
//   - 桩不产生任何"自动发送"，只返回带状态的文本候选。
package asr

import (
	"context"
	"errors"
	"fmt"

	"example.com/football-companion/services/voice/internal/turn"
)

// StubText 是固定转写内容，长度接近一句真实提问，便于看界面是否挤坏。
const StubText = "刚才那个判罚是怎么回事"

// Mode 是桩的行为模式。
type Mode string

const (
	// ModeFinalFixed 返回一段固定的最终文字（桩）。
	ModeFinalFixed Mode = "final_fixed"
	// ModeStub 是 ModeFinalFixed 的别名，语义更直白。
	ModeStub Mode = "stub"
	// ModeUncertain 返回"没听清"，用于验证不确定路径。
	ModeUncertain Mode = "uncertain"
	// ModeOff 模拟识别不可用，文字路径必须仍然可用。
	ModeOff Mode = "off"
	// ModeEngine 使用本地识别引擎（真识别）。
	ModeEngine Mode = "engine"
)

// ErrUnknownMode 表示 VOICE_ASR_MODE 取值非法。
var ErrUnknownMode = errors.New("unknown asr mode")

// ParseMode 校验并返回模式，空值按 final_fixed 处理。
func ParseMode(raw string) (Mode, error) {
	switch Mode(raw) {
	case "":
		return ModeFinalFixed, nil
	case ModeFinalFixed, ModeStub, ModeUncertain, ModeOff, ModeEngine:
		if Mode(raw) == ModeStub {
			return ModeFinalFixed, nil
		}
		return Mode(raw), nil
	}
	return "", fmt.Errorf("%w: %q（允许 final_fixed / uncertain / off）", ErrUnknownMode, raw)
}

// Result 是一次识别结果。State 取值与回合状态一致。
type Result struct {
	State  string
	Text   string
	Reason string
	Stub   bool
}

// Recognizer 把已封口的回合转成文本候选。
type Recognizer interface {
	Recognize(ctx context.Context, turnID string, frameCount int) Result
}

type stub struct{ mode Mode }

// NewStub 按模式创建桩。
func NewStub(mode Mode) Recognizer { return stub{mode: mode} }

// Mode 返回桩的当前模式。
func (s stub) Mode() Mode { return s.mode }

func (s stub) Recognize(_ context.Context, _ string, _ int) Result {
	switch s.mode {
	case ModeUncertain:
		return Result{State: turn.StateUncertain, Reason: "low_confidence", Stub: true}
	case ModeOff:
		return Result{State: turn.StateFailed, Reason: "TRANSCRIPT_UNAVAILABLE", Stub: true}
	default:
		return Result{State: turn.StateReview, Text: StubText, Stub: true}
	}
}
